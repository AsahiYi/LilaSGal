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

    var errorDescription: String? {
        switch self {
        case .unreadableArchive: return "无法读取压缩包文件。"
        case .invalidEndOfCentralDirectory: return "不是有效的 ZIP 压缩包（缺少中央目录结尾）。"
        case .unsupportedCompressionMethod(let m): return "暂不支持的 ZIP 压缩算法（method=\(m)）。"
        case .inflateFailed(let name): return "解压条目失败：\(name)"
        case .unsafeEntryPath(let name): return "检测到不安全的路径条目，已拦截：\(name)"
        }
    }
}

enum ZipExtractor {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let cdSignature: UInt32 = 0x02014b50
    private static let localSignature: UInt32 = 0x04034b50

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

        for _ in 0..<totalEntries {
            guard pos + 46 <= data.count, readUInt32(data, at: pos) == cdSignature else {
                break
            }

            let flags = readUInt16(data, at: pos + 8)
            let method = readUInt16(data, at: pos + 10)
            let compressedSize = Int(readUInt32(data, at: pos + 20))
            let uncompressedSize = Int(readUInt32(data, at: pos + 24))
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
