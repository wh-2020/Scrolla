import Foundation
import zlib

enum ZIPArchiveError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive: "无效的 EPUB/ZIP 文件格式"
        case .unsupportedCompression(let method): "不支持的 ZIP 压缩方式 (\(method))"
        case .decompressionFailed: "ZIP 解压失败"
        case .unsafePath(let path): "检测到不安全的文件路径: \(path)"
        }
    }
}

/// Lightweight, zero-dependency ZIP extractor powered by system zlib.
enum ZIPArchiveReader {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let cdHeaderSignature: UInt32 = 0x02014b50
    private static let localHeaderSignature: UInt32 = 0x04034b50

    static func extract(archiveURL: URL, to destinationURL: URL) throws {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)

        guard let eocdOffset = findEOCDOffset(in: data) else {
            throw ZIPArchiveError.invalidArchive
        }

        let entryCount = Int(data.readUInt16LE(at: eocdOffset + 10))
        let cdOffset = Int(data.readUInt32LE(at: eocdOffset + 16))
        guard cdOffset >= 0, cdOffset < data.count else {
            throw ZIPArchiveError.invalidArchive
        }

        var cursor = cdOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count,
                  data.readUInt32LE(at: cursor) == cdHeaderSignature else {
                throw ZIPArchiveError.invalidArchive
            }

            let compressionMethod = data.readUInt16LE(at: cursor + 10)
            let compressedSize = Int(data.readUInt32LE(at: cursor + 20))
            let uncompressedSize = Int(data.readUInt32LE(at: cursor + 24))
            let fileNameLength = Int(data.readUInt16LE(at: cursor + 28))
            let extraLength = Int(data.readUInt16LE(at: cursor + 30))
            let commentLength = Int(data.readUInt16LE(at: cursor + 32))
            let localHeaderOffset = Int(data.readUInt32LE(at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLength
            guard nameEnd <= data.count else { throw ZIPArchiveError.invalidArchive }

            let nameData = data.subdata(in: nameStart..<nameEnd)
            let fileName = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""

            cursor = nameEnd + extraLength + commentLength

            // Sanitize path against directory traversal
            if fileName.contains("..") || fileName.hasPrefix("/") {
                throw ZIPArchiveError.unsafePath(fileName)
            }

            let targetURL = destinationURL.appendingPathComponent(fileName)
            let standardizedDest = destinationURL.standardizedFileURL.path
            let standardizedTarget = targetURL.standardizedFileURL.path
            guard standardizedTarget == standardizedDest || standardizedTarget.hasPrefix(standardizedDest + "/") else {
                throw ZIPArchiveError.unsafePath(fileName)
            }

            if fileName.hasSuffix("/") {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            guard localHeaderOffset + 30 <= data.count,
                  data.readUInt32LE(at: localHeaderOffset) == localHeaderSignature else {
                throw ZIPArchiveError.invalidArchive
            }

            let localNameLen = Int(data.readUInt16LE(at: localHeaderOffset + 26))
            let localExtraLen = Int(data.readUInt16LE(at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= data.count else {
                throw ZIPArchiveError.invalidArchive
            }

            let compressedSlice = data.subdata(in: payloadStart..<payloadEnd)
            let outputData: Data
            switch compressionMethod {
            case 0:
                outputData = compressedSlice
            case 8:
                outputData = try inflateRawDeflate(compressedSlice, expectedSize: uncompressedSize)
            default:
                throw ZIPArchiveError.unsupportedCompression(compressionMethod)
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try outputData.write(to: targetURL, options: .atomic)
        }
    }

    private static func findEOCDOffset(in data: Data) -> Int? {
        let minOffset = max(0, data.count - 65557)
        var offset = data.count - 22
        while offset >= minOffset {
            if data.readUInt32LE(at: offset) == eocdSignature {
                return offset
            }
            offset -= 1
        }
        return nil
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        if compressed.isEmpty {
            return Data()
        }

        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw ZIPArchiveError.decompressionFailed
        }
        defer { inflateEnd(&stream) }

        var output = Data(count: max(expectedSize, compressed.count * 2, 1024))
        var totalOut = 0

        let status: Int32 = compressed.withUnsafeBytes { srcBuffer in
            guard let srcPtr = srcBuffer.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr)
            stream.avail_in = uInt(compressed.count)

            while true {
                if totalOut >= output.count {
                    output.count += max(output.count, 4096)
                }
                let remaining = output.count - totalOut
                let inflateResult = output.withUnsafeMutableBytes { dstBuffer -> Int32 in
                    guard let dstBase = dstBuffer.bindMemory(to: Bytef.self).baseAddress else {
                        return Z_MEM_ERROR
                    }
                    stream.next_out = dstBase.advanced(by: totalOut)
                    stream.avail_out = uInt(remaining)
                    return inflate(&stream, Z_NO_FLUSH)
                }

                totalOut = Int(stream.total_out)
                if inflateResult == Z_STREAM_END {
                    return Z_STREAM_END
                } else if inflateResult != Z_OK {
                    return inflateResult
                }
            }
        }

        guard status == Z_STREAM_END else {
            throw ZIPArchiveError.decompressionFailed
        }
        output.count = totalOut
        return output
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}
