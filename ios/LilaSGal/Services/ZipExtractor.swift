import Compression
import Foundation

/// Pure-Swift, zero-dependency streaming ZIP / ZIP64 extractor and archiver using Apple's built-in `Compression` framework.
/// - Supports ZIP64 archives (> 4 GB total / > 65,535 entries / > 4 GB individual files)
/// - Constant ~512 KB RAM footprint via chunked `compression_stream` (no whole-file RAM buffering)
/// - Supports UTF-8, GB18030/GBK (CP936), and Shift-JIS (CP932) entry names
/// - Enforces strict Zip-Slip protection, actual-output zip-bomb bounds, encrypted-entry rejection, and streaming CRC-32 verification.
enum ZipExtractorError: LocalizedError {
    case unreadableArchive
    case invalidEndOfCentralDirectory
    case unsupportedCompressionMethod(UInt16)
    case inflateFailed(String)
    case unsafeEntryPath(String)
    case exceedsTotalSizeLimit(Int64)
    case exceedsEntrySizeLimit(String, Int64)
    case exceedsFileCountLimit(Int)
    case crcMismatch(String)
    case encryptedEntry(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive: return "无法读取压缩包文件。"
        case .invalidEndOfCentralDirectory: return "不是有效的 ZIP 压缩包（缺少中央目录结尾）。"
        case .unsupportedCompressionMethod(let m): return "暂不支持的 ZIP 压缩算法（method=\(m)）。"
        case .inflateFailed(let name): return "解压条目失败：\(name)"
        case .unsafeEntryPath(let name): return "检测到不安全的路径条目，已拦截：\(name)"
        case .exceedsTotalSizeLimit(let limit): return "压缩包解压后总大小超过上限（\(limit / 1024 / 1024 / 1024) GB），已停止解压。"
        case .exceedsEntrySizeLimit(let name, let limit): return "单个文件过大（\(name)，超过 \(limit / 1024 / 1024 / 1024) GB），已停止解压。"
        case .exceedsFileCountLimit(let limit): return "压缩包文件数超过上限（\(limit) 个），已停止解压。"
        case .crcMismatch(let name): return "解压校验失败（CRC 不符）：\(name)"
        case .encryptedEntry(let name): return "压缩包条目已加密，暂不支持解密：\(name)，请先解密或用原地导入。"
        }
    }
}

enum ZipExtractor {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let zip64EocdLocatorSignature: UInt32 = 0x07064b50
    private static let zip64EocdSignature: UInt32 = 0x06064b50
    private static let cdSignature: UInt32 = 0x02014b50
    private static let localSignature: UInt32 = 0x04034b50

    // [AGT-Neon 2026-12-15] Raised to 16 GB total / 8 GB single entry with streaming chunked I/O + ZIP64
    // so full 3–12 GB multi-XP3/CPZ Galgame ZIP archives unpack smoothly without iOS memory pressure.
    private static let maxTotalUncompressedBytes: Int64 = 16 * 1024 * 1024 * 1024
    private static let maxEntryUncompressedBytes: Int64 = 8 * 1024 * 1024 * 1024
    private static let maxFileCount: Int = 200_000
    private static let streamChunkSize: Int = 256 * 1024

    static func extract(zipURL: URL, to destinationDir: URL) throws -> Int {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: zipURL.path)
        guard let fileSizeNum = attrs[.size] as? NSNumber else {
            throw ZipExtractorError.unreadableArchive
        }
        let fileSize = fileSizeNum.uint64Value
        guard fileSize >= 22 else {
            throw ZipExtractorError.invalidEndOfCentralDirectory
        }

        let reader = try FileHandle(forReadingFrom: zipURL)
        defer { try? reader.close() }

        // 1. Locate End of Central Directory (last <= 65,557 bytes)
        let tailLen = Int(min(fileSize, 65_557))
        let tailOffset = fileSize - UInt64(tailLen)
        let tailData = try readExact(from: reader, offset: tailOffset, length: tailLen)

        var eocdLocalPos: Int?
        var cursor = tailData.count - 22
        while cursor >= 0 {
            if readUInt32(tailData, at: cursor) == eocdSignature {
                eocdLocalPos = cursor
                break
            }
            cursor -= 1
        }
        guard let eocdRel = eocdLocalPos else {
            throw ZipExtractorError.invalidEndOfCentralDirectory
        }
        let eocdFileOffset = tailOffset + UInt64(eocdRel)

        var totalEntries = UInt64(readUInt16(tailData, at: eocdRel + 10))
        var cdSize = UInt64(readUInt32(tailData, at: eocdRel + 12))
        var cdOffset = UInt64(readUInt32(tailData, at: eocdRel + 16))

        // 2. Check for ZIP64 End of Central Directory Locator immediately preceding EOCD
        if eocdFileOffset >= 20 {
            let locatorData = try readExact(from: reader, offset: eocdFileOffset - 20, length: 20)
            if readUInt32(locatorData, at: 0) == zip64EocdLocatorSignature {
                let zip64EocdOffset = readUInt64(locatorData, at: 8)
                if fitsInRange(offset: zip64EocdOffset, length: 56, limit: fileSize) {
                    let z64Data = try readExact(from: reader, offset: zip64EocdOffset, length: 56)
                    if readUInt32(z64Data, at: 0) == zip64EocdSignature {
                        let z64Entries = readUInt64(z64Data, at: 32)
                        let z64CdSize = readUInt64(z64Data, at: 40)
                        let z64CdOffset = readUInt64(z64Data, at: 48)
                        if totalEntries == 0xFFFF { totalEntries = z64Entries }
                        if cdSize == 0xFFFFFFFF { cdSize = z64CdSize }
                        if cdOffset == 0xFFFFFFFF { cdOffset = z64CdOffset }
                    }
                }
            }
        }

        guard cdOffset <= fileSize, fitsInRange(offset: cdOffset, length: cdSize, limit: fileSize) else {
            throw ZipExtractorError.invalidEndOfCentralDirectory
        }
        guard totalEntries <= UInt64(maxFileCount) else {
            throw ZipExtractorError.exceedsFileCountLimit(maxFileCount)
        }

        // Read Central Directory metadata (typically a few KB to a few MB even for multi-GB archives)
        guard cdSize <= 256 * 1024 * 1024 else {
            throw ZipExtractorError.unreadableArchive
        }
        let cdData = try readExact(from: reader, offset: cdOffset, length: Int(cdSize))

        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let canonicalRoot = destinationDir.standardizedFileURL.path

        var pos = 0
        var extractedFiles = 0
        var totalUncompressedBytes: Int64 = 0

        for _ in 0..<totalEntries {
            guard pos + 46 <= cdData.count, readUInt32(cdData, at: pos) == cdSignature else {
                throw ZipExtractorError.unreadableArchive
            }

            let flags = readUInt16(cdData, at: pos + 8)
            let method = readUInt16(cdData, at: pos + 10)
            let expectedCRC32 = readUInt32(cdData, at: pos + 16)
            var compressedSize = UInt64(readUInt32(cdData, at: pos + 20))
            var uncompressedSize = UInt64(readUInt32(cdData, at: pos + 24))
            let nameLen = Int(readUInt16(cdData, at: pos + 28))
            let extraLen = Int(readUInt16(cdData, at: pos + 30))
            let commentLen = Int(readUInt16(cdData, at: pos + 32))
            var localHeaderOffset = UInt64(readUInt32(cdData, at: pos + 42))

            let nameStart = pos + 46
            let nameEnd = nameStart + nameLen
            let extraEnd = nameEnd + extraLen
            guard extraEnd + commentLen <= cdData.count else {
                throw ZipExtractorError.unreadableArchive
            }

            // Parse ZIP64 Extended Information Extra Field (ID 0x0001) when any 32-bit sentinel is 0xFFFFFFFF
            if uncompressedSize == 0xFFFFFFFF || compressedSize == 0xFFFFFFFF || localHeaderOffset == 0xFFFFFFFF {
                parseZip64ExtraField(
                    cdData,
                    start: nameEnd,
                    end: extraEnd,
                    uncompressedSize: &uncompressedSize,
                    compressedSize: &compressedSize,
                    localHeaderOffset: &localHeaderOffset
                )
            }

            let nameBytes = cdData.subdata(in: nameStart..<nameEnd)
            let rawName = decodeEntryName(nameBytes, isUTF8: (flags & 0x0800) != 0)
            let normalizedName = rawName.replacingOccurrences(of: "\\", with: "/")
            pos = extraEnd + commentLen

            if normalizedName.isEmpty || normalizedName == "." || normalizedName == "./" || normalizedName.hasPrefix("__MACOSX/") {
                continue
            }

            let targetURL = destinationDir.appendingPathComponent(normalizedName).standardizedFileURL
            if targetURL.path == canonicalRoot {
                if normalizedName.hasSuffix("/") { continue }
                throw ZipExtractorError.unsafeEntryPath(normalizedName)
            }
            guard targetURL.path.hasPrefix(canonicalRoot + "/") else {
                throw ZipExtractorError.unsafeEntryPath(normalizedName)
            }

            if normalizedName.hasSuffix("/") {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            if (flags & 0x0001) != 0 {
                throw ZipExtractorError.encryptedEntry(normalizedName)
            }

            if uncompressedSize > UInt64(maxEntryUncompressedBytes) {
                throw ZipExtractorError.exceedsEntrySizeLimit(normalizedName, maxEntryUncompressedBytes)
            }
            if extractedFiles >= maxFileCount {
                throw ZipExtractorError.exceedsFileCountLimit(maxFileCount)
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            guard fitsInRange(offset: localHeaderOffset, length: 30, limit: fileSize) else {
                throw ZipExtractorError.unreadableArchive
            }
            let localHdr = try readExact(from: reader, offset: localHeaderOffset, length: 30)
            guard readUInt32(localHdr, at: 0) == localSignature else {
                throw ZipExtractorError.unreadableArchive
            }
            let localNameLen = UInt64(readUInt16(localHdr, at: 26))
            let localExtraLen = UInt64(readUInt16(localHdr, at: 28))
            let (hdrEnd, ov1) = localHeaderOffset.addingReportingOverflow(30)
            let (nameEndOff, ov2) = hdrEnd.addingReportingOverflow(localNameLen)
            let (payloadOffset, ov3) = nameEndOff.addingReportingOverflow(localExtraLen)
            guard !ov1, !ov2, !ov3,
                  fitsInRange(offset: payloadOffset, length: compressedSize, limit: fileSize) else {
                throw ZipExtractorError.unreadableArchive
            }

            // Stream directly to a temporary sibling file so RAM stays constant (~512 KB) even for 4+ GB entries
            let tempURL = targetURL.deletingLastPathComponent()
                .appendingPathComponent(".lilas_unpack_\(UUID().uuidString).tmp")
            fm.createFile(atPath: tempURL.path, contents: nil)
            defer {
                if fm.fileExists(atPath: tempURL.path) {
                    try? fm.removeItem(at: tempURL)
                }
            }

            let writtenBytes: Int64
            let computedCRC: UInt32
            do {
                let writer = try FileHandle(forWritingTo: tempURL)
                defer { try? writer.close() }

                let remainingBudget = maxTotalUncompressedBytes - totalUncompressedBytes
                let entryBudget = min(maxEntryUncompressedBytes, remainingBudget)

                switch method {
                case 0:
                    (writtenBytes, computedCRC) = try streamStored(
                        reader: reader,
                        offset: payloadOffset,
                        length: compressedSize,
                        writer: writer,
                        maxBytes: entryBudget,
                        entryName: normalizedName
                    )
                case 8:
                    (writtenBytes, computedCRC) = try streamInflate(
                        reader: reader,
                        offset: payloadOffset,
                        compressedLength: compressedSize,
                        writer: writer,
                        maxBytes: entryBudget,
                        entryName: normalizedName
                    )
                default:
                    throw ZipExtractorError.unsupportedCompressionMethod(method)
                }
            }

            if computedCRC != expectedCRC32 {
                throw ZipExtractorError.crcMismatch(normalizedName)
            }
            totalUncompressedBytes += writtenBytes
            if totalUncompressedBytes > maxTotalUncompressedBytes {
                throw ZipExtractorError.exceedsTotalSizeLimit(maxTotalUncompressedBytes)
            }

            var existingIsDir: ObjCBool = false
            if fm.fileExists(atPath: targetURL.path, isDirectory: &existingIsDir) {
                guard !existingIsDir.boolValue else {
                    throw ZipExtractorError.unsafeEntryPath(normalizedName)
                }
                try fm.removeItem(at: targetURL)
            }
            try fm.moveItem(at: tempURL, to: targetURL)
            extractedFiles += 1
        }

        return extractedFiles
    }

    // MARK: - Pure-Swift Save Archive Writer (for Apple Files / iCloud Drive Export)

    /// Packs a directory tree into a clean, portable standard ZIP archive (UTF-8 filenames + IEEE CRC-32).
    static func createArchive(fromDirectory sourceDir: URL, to destinationZipURL: URL) throws -> Int {
        let fm = FileManager.default
        let rootURL = sourceDir.standardizedFileURL
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw ZipExtractorError.unreadableArchive
        }

        var fileEntries: [(relPath: String, url: URL)] = []
        for case let item as URL in enumerator {
            guard (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let stdPath = item.standardizedFileURL.path
            guard stdPath.hasPrefix(rootPath) else { continue }
            let rel = String(stdPath.dropFirst(rootPath.count))
            if !rel.isEmpty {
                fileEntries.append((rel, item))
            }
        }
        fileEntries.sort { $0.relPath < $1.relPath }

        guard fileEntries.count <= Int(UInt16.max) else {
            throw ZipExtractorError.exceedsFileCountLimit(Int(UInt16.max))
        }

        if fm.fileExists(atPath: destinationZipURL.path) {
            try fm.removeItem(at: destinationZipURL)
        }
        try fm.createDirectory(at: destinationZipURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: destinationZipURL.path, contents: nil)
        let writer = try FileHandle(forWritingTo: destinationZipURL)
        defer { try? writer.close() }

        struct CentralEntry {
            let nameData: Data
            let crc: UInt32
            let size: UInt32
            let localOffset: UInt32
        }

        var centralEntries: [CentralEntry] = []
        var currentOffset: UInt64 = 0

        for entry in fileEntries {
            let nameData = Data(entry.relPath.utf8)
            guard nameData.count <= Int(UInt16.max) else {
                throw ZipExtractorError.unsafeEntryPath(entry.relPath)
            }
            let fileData = try Data(contentsOf: entry.url, options: .mappedIfSafe)
            guard UInt64(fileData.count) <= UInt64(UInt32.max),
                  currentOffset <= UInt64(UInt32.max) else {
                throw ZipExtractorError.exceedsEntrySizeLimit(entry.relPath, Int64(UInt32.max))
            }
            let crc = crc32Update(0xFFFFFFFF, data: fileData) ^ 0xFFFFFFFF
            let size32 = UInt32(fileData.count)
            let localOffset32 = UInt32(currentOffset)

            var localHdr = Data()
            appendUInt32(&localHdr, localSignature)
            appendUInt16(&localHdr, 20)     // version needed
            appendUInt16(&localHdr, 0x0800) // UTF-8 filename flag
            appendUInt16(&localHdr, 0)      // method: Stored (fast & universally compatible)
            appendUInt16(&localHdr, 0)      // mod time
            appendUInt16(&localHdr, 0)      // mod date
            appendUInt32(&localHdr, crc)
            appendUInt32(&localHdr, size32)
            appendUInt32(&localHdr, size32)
            appendUInt16(&localHdr, UInt16(nameData.count))
            appendUInt16(&localHdr, 0)
            localHdr.append(nameData)

            try writer.write(contentsOf: localHdr)
            if !fileData.isEmpty {
                try writer.write(contentsOf: fileData)
            }
            currentOffset += UInt64(localHdr.count + fileData.count)
            centralEntries.append(CentralEntry(nameData: nameData, crc: crc, size: size32, localOffset: localOffset32))
        }

        let cdStartOffset = currentOffset
        var cdData = Data()
        for c in centralEntries {
            appendUInt32(&cdData, cdSignature)
            appendUInt16(&cdData, 20)
            appendUInt16(&cdData, 20)
            appendUInt16(&cdData, 0x0800)
            appendUInt16(&cdData, 0)
            appendUInt16(&cdData, 0)
            appendUInt16(&cdData, 0)
            appendUInt32(&cdData, c.crc)
            appendUInt32(&cdData, c.size)
            appendUInt32(&cdData, c.size)
            appendUInt16(&cdData, UInt16(c.nameData.count))
            appendUInt16(&cdData, 0)
            appendUInt16(&cdData, 0)
            appendUInt16(&cdData, 0)
            appendUInt16(&cdData, 0)
            appendUInt32(&cdData, 0)
            appendUInt32(&cdData, c.localOffset)
            cdData.append(c.nameData)
        }
        guard cdStartOffset <= UInt64(UInt32.max),
              UInt64(cdData.count) <= UInt64(UInt32.max) else {
            throw ZipExtractorError.exceedsTotalSizeLimit(Int64(UInt32.max))
        }
        if !cdData.isEmpty {
            try writer.write(contentsOf: cdData)
        }

        var eocd = Data()
        appendUInt32(&eocd, eocdSignature)
        appendUInt16(&eocd, 0)
        appendUInt16(&eocd, 0)
        appendUInt16(&eocd, UInt16(clamping: centralEntries.count))
        appendUInt16(&eocd, UInt16(clamping: centralEntries.count))
        appendUInt32(&eocd, UInt32(clamping: cdData.count))
        appendUInt32(&eocd, UInt32(clamping: cdStartOffset))
        appendUInt16(&eocd, 0)
        try writer.write(contentsOf: eocd)

        return centralEntries.count
    }

    // MARK: - Streaming Decoders

    private static func streamStored(
        reader: FileHandle,
        offset: UInt64,
        length: UInt64,
        writer: FileHandle,
        maxBytes: Int64,
        entryName: String
    ) throws -> (Int64, UInt32) {
        if length > UInt64(max(0, maxBytes)) {
            throw ZipExtractorError.exceedsEntrySizeLimit(entryName, maxEntryUncompressedBytes)
        }
        try reader.seek(toOffset: offset)
        var remaining = length
        var written: Int64 = 0
        var crc: UInt32 = 0xFFFFFFFF

        while remaining > 0 {
            let toRead = Int(min(remaining, UInt64(streamChunkSize)))
            guard let chunk = try reader.read(upToCount: toRead), !chunk.isEmpty else {
                throw ZipExtractorError.unreadableArchive
            }
            crc = crc32Update(crc, data: chunk)
            try writer.write(contentsOf: chunk)
            written += Int64(chunk.count)
            remaining -= UInt64(chunk.count)
        }
        return (written, crc ^ 0xFFFFFFFF)
    }

    private static func streamInflate(
        reader: FileHandle,
        offset: UInt64,
        compressedLength: UInt64,
        writer: FileHandle,
        maxBytes: Int64,
        entryName: String
    ) throws -> (Int64, UInt32) {
        if compressedLength == 0 {
            return (0, 0)
        }
        try reader.seek(toOffset: offset)

        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }

        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipExtractorError.inflateFailed(entryName)
        }
        defer { compression_stream_destroy(stream) }

        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: streamChunkSize)
        defer { dstBuffer.deallocate() }

        var remainingIn = compressedLength
        var totalOut: Int64 = 0
        var crc: UInt32 = 0xFFFFFFFF
        var status: compression_status = COMPRESSION_STATUS_OK

        while status != COMPRESSION_STATUS_END {
            let chunk: Data
            if remainingIn > 0 {
                let toRead = Int(min(remainingIn, UInt64(streamChunkSize)))
                guard let readData = try reader.read(upToCount: toRead), !readData.isEmpty else {
                    throw ZipExtractorError.inflateFailed(entryName)
                }
                chunk = readData
                remainingIn -= UInt64(chunk.count)
            } else {
                chunk = Data()
            }

            let flags: Int32 = remainingIn == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            try chunk.withUnsafeBytes { srcRaw in
                stream.pointee.src_ptr = srcRaw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(dstBuffer)
                stream.pointee.src_size = chunk.count

                while true {
                    stream.pointee.dst_ptr = dstBuffer
                    stream.pointee.dst_size = streamChunkSize
                    status = compression_stream_process(stream, flags)

                    let produced = streamChunkSize - stream.pointee.dst_size
                    if produced > 0 {
                        totalOut += Int64(produced)
                        if totalOut > maxBytes {
                            throw ZipExtractorError.exceedsEntrySizeLimit(entryName, maxEntryUncompressedBytes)
                        }
                        let outSlice = Data(bytesNoCopy: dstBuffer, count: produced, deallocator: .none)
                        crc = crc32Update(crc, data: outSlice)
                        try writer.write(contentsOf: outSlice)
                    }

                    if status == COMPRESSION_STATUS_END {
                        break
                    }
                    if status == COMPRESSION_STATUS_ERROR {
                        throw ZipExtractorError.inflateFailed(entryName)
                    }
                    // Need more input when src_size reached 0 and dst wasn't filled
                    if stream.pointee.src_size == 0 && produced < streamChunkSize {
                        if remainingIn == 0 && flags != 0 {
                            // Finalize loop didn't hit END and has no more input
                            throw ZipExtractorError.inflateFailed(entryName)
                        }
                        break
                    }
                }
            }
        }

        return (totalOut, crc ^ 0xFFFFFFFF)
    }

    // MARK: - Binary Helpers

    private static func fitsInRange(offset: UInt64, length: UInt64, limit: UInt64) -> Bool {
        offset <= limit && length <= limit - offset
    }

    private static func readExact(from handle: FileHandle, offset: UInt64, length: Int) throws -> Data {
        guard length > 0 else { return Data() }
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: length), data.count == length else {
            throw ZipExtractorError.unreadableArchive
        }
        return data
    }

    private static func parseZip64ExtraField(
        _ cdData: Data,
        start: Int,
        end: Int,
        uncompressedSize: inout UInt64,
        compressedSize: inout UInt64,
        localHeaderOffset: inout UInt64
    ) {
        var p = start
        while p + 4 <= end {
            let headerID = readUInt16(cdData, at: p)
            let fieldSize = Int(readUInt16(cdData, at: p + 2))
            p += 4
            let fieldEnd = min(end, p + fieldSize)
            if headerID == 0x0001 {
                var f = p
                if uncompressedSize == 0xFFFFFFFF, f + 8 <= fieldEnd {
                    uncompressedSize = readUInt64(cdData, at: f)
                    f += 8
                }
                if compressedSize == 0xFFFFFFFF, f + 8 <= fieldEnd {
                    compressedSize = readUInt64(cdData, at: f)
                    f += 8
                }
                if localHeaderOffset == 0xFFFFFFFF, f + 8 <= fieldEnd {
                    localHeaderOffset = readUInt64(cdData, at: f)
                }
                return
            }
            p = fieldEnd
        }
    }

    private static func decodeEntryName(_ bytes: Data, isUTF8: Bool) -> String {
        if let utf8 = String(data: bytes, encoding: .utf8) {
            return utf8
        }
        if isUTF8 {
            return String(decoding: bytes, as: UTF8.self)
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gbk = String(data: bytes, encoding: String.Encoding(rawValue: gb18030)) {
            return gbk
        }
        if let sjis = String(data: bytes, encoding: .shiftJIS) {
            return sjis
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32Update(_ initial: UInt32, data: Data) -> UInt32 {
        var crc = initial
        data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = raw.count
            for i in 0..<count {
                crc = crc32Table[Int((crc ^ UInt32(ptr[i])) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64(_ data: Data, at offset: Int) -> UInt64 {
        UInt64(readUInt32(data, at: offset)) | (UInt64(readUInt32(data, at: offset + 4)) << 32)
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
