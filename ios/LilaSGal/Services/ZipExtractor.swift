import Compression
import Foundation

/// Pure-Swift, zero-dependency ZIP extractor using Apple's built-in `Compression` framework.
/// Supports UTF-8, GBK (CP936), and Shift-JIS (CP932) entry names common in Chinese/Japanese Galgame archives,
/// and enforces strict Zip-Slip path traversal protection.
enum ZipExtractorError: LocalizedError {
    case unreadableArchive
    case invalidEndOfCentralDirectory
    case unsupportedCompressionMethod(UInt16)
    case inflateFailed(String)
    case unsafeEntryPath(String)
    // [Muse 2026-12-11] 新增：zip bomb 防护的报错；原因：原先无总大小/数量上限，恶意压缩包可撑爆磁盘内存。
    case exceedsTotalSizeLimit(Int64)
    case exceedsEntrySizeLimit(String, Int64)
    case exceedsFileCountLimit(Int)
    case crcMismatch(String)
    // [Muse 2026-12-11] 新增：加密条目拒绝；原因：QK-REVIEW 服务层“ZipExtractor 未处理加密条目”（高）——
    // 加密条目没有口令根本解不开，原先会把密文当明文解（stored 直接写出密文、deflate 解压失败或 CRC 不符），
    // 报错含糊且可能落盘垃圾文件；现在 general-purpose flag bit 0 置位即明确拒掉，提示用户用原地导入或先解密。
    case encryptedEntry(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive: return "无法读取压缩包文件。"
        case .invalidEndOfCentralDirectory: return "不是有效的 ZIP 压缩包（缺少中央目录结尾）。"
        case .unsupportedCompressionMethod(let m): return "暂不支持的 ZIP 压缩算法（method=\(m)）。"
        case .inflateFailed(let name): return "解压条目失败：\(name)"
        case .unsafeEntryPath(let name): return "检测到不安全的路径条目，已拦截：\(name)"
        case .exceedsTotalSizeLimit(let limit): return "压缩包解压后总大小超过上限（\(limit / 1024 / 1024) MB），已停止解压。"
        case .exceedsEntrySizeLimit(let name, let limit): return "单个文件过大（\(name)，超过 \(limit / 1024 / 1024) MB），已停止解压。"
        case .exceedsFileCountLimit(let limit): return "压缩包文件数超过上限（\(limit) 个），已停止解压。"
        case .crcMismatch(let name): return "解压校验失败（CRC 不符）：\(name)"
        case .encryptedEntry(let name): return "压缩包条目已加密，暂不支持解密：\(name)，请先解密或用原地导入。"
        }
    }
}

enum ZipExtractor {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let cdSignature: UInt32 = 0x02014b50
    private static let localSignature: UInt32 = 0x04034b50

    // [Muse 2026-12-11] 新增：zip bomb 上限；数值来源：任务约定——总 2GB（单体 Galgame 压缩包多在 2GB 内，超过请用原地导入）、单文件 1GB、文件数 10 万（EOCD 总条数字段本身是 UInt16，上限 65535，此处为纵深防御）；zip bomb 通常膨胀数百至数千倍，这些上限足以拦截。
    private static let maxTotalUncompressedBytes: Int64 = 2 * 1024 * 1024 * 1024
    private static let maxEntryUncompressedBytes: Int64 = 1 * 1024 * 1024 * 1024
    private static let maxFileCount: Int = 100_000

    static func extract(zipURL: URL, to destinationDir: URL) throws -> Int {
        let data = try Data(contentsOf: zipURL, options: .mappedIfSafe)
        guard data.count >= 22 else { throw ZipExtractorError.invalidEndOfCentralDirectory }

        let searchStart = max(0, data.count - 65557)
        var eocdOffset: Int?
        var cursor = data.count - 22
        while cursor >= searchStart {
            if readUInt32(data, at: cursor) == eocdSignature {
                eocdOffset = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd = eocdOffset else { throw ZipExtractorError.invalidEndOfCentralDirectory }

        let totalEntries = Int(readUInt16(data, at: eocd + 10))
        let cdOffset = Int(readUInt32(data, at: eocd + 16))
        guard cdOffset >= 0, cdOffset < data.count else {
            throw ZipExtractorError.invalidEndOfCentralDirectory
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let canonicalRoot = destinationDir.standardizedFileURL.path

        var pos = cdOffset
        var extractedFiles = 0
        // [Muse 2026-12-11] 新增：累计未压缩大小；原因：zip bomb 检查要在膨胀前用 central directory 声明的大小先算账。
        var totalUncompressedBytes: Int64 = 0

        for _ in 0..<totalEntries {
            guard pos + 46 <= data.count, readUInt32(data, at: pos) == cdSignature else {
                break
            }

            let flags = readUInt16(data, at: pos + 8)
            let method = readUInt16(data, at: pos + 10)
            let compressedSize = Int(readUInt32(data, at: pos + 20))
            let uncompressedSize = Int(readUInt32(data, at: pos + 24))
            // [Muse 2026-12-11] 新增：central directory 的 crc32 字段（偏移 +16），解压后校验用；原因：原来不校验，损坏/篡改的条目会静默写入。
            let expectedCRC32 = readUInt32(data, at: pos + 16)
            let nameLen = Int(readUInt16(data, at: pos + 28))
            let extraLen = Int(readUInt16(data, at: pos + 30))
            let commentLen = Int(readUInt16(data, at: pos + 32))
            let localHeaderOffset = Int(readUInt32(data, at: pos + 42))

            let nameStart = pos + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= data.count else { break }

            let nameBytes = data.subdata(in: nameStart..<nameEnd)
            let rawName = decodeEntryName(nameBytes, isUTF8: (flags & 0x0800) != 0)
            let normalizedName = rawName.replacingOccurrences(of: "\\", with: "/")

            pos = nameEnd + extraLen + commentLen

            // Skip macOS metadata clutter
            if normalizedName.isEmpty || normalizedName.hasPrefix("__MACOSX/") {
                continue
            }

            let targetURL = destinationDir.appendingPathComponent(normalizedName).standardizedFileURL
            guard targetURL.path.hasPrefix(canonicalRoot + "/") || targetURL.path == canonicalRoot else {
                throw ZipExtractorError.unsafeEntryPath(normalizedName)
            }

            if normalizedName.hasSuffix("/") {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            // [Muse 2026-12-11] 新增：拒绝加密条目（general-purpose bit flag bit 0）；原因见 encryptedEntry 注释。
            // 位置在目录分支之后、大小算账之前：加密条目不计入解压预算，直接拒掉。
            if (flags & 0x0001) != 0 {
                throw ZipExtractorError.encryptedEntry(normalizedName)
            }

            // [Muse 2026-12-11] 新增：zip bomb 上限检查（用 central directory 声明的未压缩大小先算账，膨胀前拦截）；原因：原先无上限，恶意包可在 inflate 时撑爆内存/磁盘。
            if Int64(uncompressedSize) > maxEntryUncompressedBytes {
                throw ZipExtractorError.exceedsEntrySizeLimit(normalizedName, maxEntryUncompressedBytes)
            }
            totalUncompressedBytes += Int64(uncompressedSize)
            if totalUncompressedBytes > maxTotalUncompressedBytes {
                throw ZipExtractorError.exceedsTotalSizeLimit(maxTotalUncompressedBytes)
            }
            if extractedFiles >= maxFileCount {
                throw ZipExtractorError.exceedsFileCountLimit(maxFileCount)
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            guard localHeaderOffset + 30 <= data.count,
                  readUInt32(data, at: localHeaderOffset) == localSignature else {
                throw ZipExtractorError.unreadableArchive
            }
            let localNameLen = Int(readUInt16(data, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(data, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadEnd <= data.count else { throw ZipExtractorError.unreadableArchive }

            let payload = data.subdata(in: payloadStart..<payloadEnd)
            let outputData: Data
            switch method {
            case 0: // Stored
                outputData = payload
            case 8: // Deflate (raw RFC 1951 -> COMPRESSION_ZLIB in Apple Compression)
                outputData = try inflateRawDeflate(payload, expectedSize: uncompressedSize, entryName: normalizedName)
            default:
                throw ZipExtractorError.unsupportedCompressionMethod(method)
            }

            // [Muse 2026-12-11] 新增：解压后校验 CRC32（写入磁盘前）；原因：见 expectedCRC32 注释。
            if crc32(outputData) != expectedCRC32 {
                throw ZipExtractorError.crcMismatch(normalizedName)
            }

            try outputData.write(to: targetURL, options: .atomic)
            extractedFiles += 1
        }

        return extractedFiles
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int, entryName: String) throws -> Data {
        if expectedSize == 0 { return Data() }
        let dstCapacity = max(expectedSize + 64, 1024)
        var dst = Data(count: dstCapacity)
        let decodedCount: Int = dst.withUnsafeMutableBytes { dstBuf in
            compressed.withUnsafeBytes { srcBuf in
                guard let dstBase = dstBuf.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = srcBuf.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    dstBase,
                    dstCapacity,
                    srcBase,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0 else {
            throw ZipExtractorError.inflateFailed(entryName)
        }
        dst.count = decodedCount
        return dst
    }

    private static func decodeEntryName(_ bytes: Data, isUTF8: Bool) -> String {
        if isUTF8, let utf8 = String(data: bytes, encoding: .utf8) {
            return utf8
        }
        if let utf8 = String(data: bytes, encoding: .utf8) {
            return utf8
        }
        // Fallback for Chinese (GB18030/GBK) then Japanese (Shift-JIS) ZIP archives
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

    // [Muse 2026-12-11] 新增：标准 CRC-32（IEEE 802.3，多项式 0xEDB88320）查表实现；原因：ZipExtractor 原先无 CRC 校验，校验需要它。
    private static let crc32Table: [UInt32] = {
        (0..<256).map { i in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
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
}
