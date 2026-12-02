import Foundation
import zlib

/// 轻量级流式 ZIP / ZIP64 读写器（仅依赖系统 zlib）。
/// - 写入：`STORE`（适用于已压缩图片，流式直写不占内存）与 raw `DEFLATE`（适用于 JSON 元数据）。
/// - 读取：仅定位 Central Directory 后按需解压单个条目（如 O(1) 读取 `manifest.json`）。
enum ZipArchiveError: LocalizedError {
    case invalidArchive(String)
    case entryNotFound(String)
    case crcMismatch(String)
    case compressionFailed(Int32)
    case ioFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive(let msg): return "Invalid ZIP archive: \(msg)"
        case .entryNotFound(let name): return "ZIP entry not found: \(name)"
        case .crcMismatch(let name): return "ZIP CRC32 mismatch for \(name)"
        case .compressionFailed(let code): return "zlib error: \(code)"
        case .ioFailed(let msg): return "ZIP I/O error: \(msg)"
        }
    }
}

private struct ZipCentralRecord {
    let name: String
    let method: UInt16
    let crc32: UInt32
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    let localHeaderOffset: UInt64
}

final class ZipArchiveWriter {
    private let handle: FileHandle
    private var records: [ZipCentralRecord] = []
    private var currentOffset: UInt64 = 0
    private var finalized = false

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        self.handle = try FileHandle(forWritingTo: url)
    }

    deinit {
        try? handle.close()
    }

    func addData(_ data: Data, name: String, compress: Bool) throws {
        precondition(!finalized)
        let crc = Self.crc32(of: data)
        let uncompressedSize = UInt64(data.count)
        let payload: Data
        let method: UInt16
        if compress && !data.isEmpty && uInt(exactly: data.count) != nil {
            let deflated = try Self.deflateRaw(data)
            if deflated.count < data.count {
                payload = deflated
                method = 8
            } else {
                payload = data
                method = 0
            }
        } else {
            payload = data
            method = 0
        }
        let compressedSize = UInt64(payload.count)
        let localOffset = currentOffset
        try writeLocalHeader(name: name, method: method, crc: crc,
                               compressedSize: compressedSize, uncompressedSize: uncompressedSize)
        try handle.write(contentsOf: payload)
        currentOffset += compressedSize
        records.append(ZipCentralRecord(
            name: name, method: method, crc32: crc,
            compressedSize: compressedSize, uncompressedSize: uncompressedSize,
            localHeaderOffset: localOffset
        ))
    }

    /// 流式把磁盘文件写入归档（默认 STORE，用于无损图片，峰值内存仅 256 KiB）。
    func addFile(at fileURL: URL, name: String) throws {
        precondition(!finalized)
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let reader = try FileHandle(forReadingFrom: fileURL)
        defer { try? reader.close() }

        // 先扫一遍计算 CRC32（大文件也只占 256 KiB 缓冲，避免回写 local header 时 seek）。
        var crc: uLong = zlib.crc32(0, nil, 0)
        while true {
            let hasChunk = try autoreleasepool {
                guard let chunk = try reader.read(upToCount: 256 * 1024), !chunk.isEmpty else { return false }
                crc = chunk.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return crc }
                    return zlib.crc32(crc, base, uInt(chunk.count))
                }
                return true
            }
            if !hasChunk { break }
        }
        try reader.seek(toOffset: 0)

        let localOffset = currentOffset
        let crc32Val = UInt32(crc & 0xFFFF_FFFF)
        try writeLocalHeader(name: name, method: 0, crc: crc32Val,
                               compressedSize: fileSize, uncompressedSize: fileSize)
        while true {
            let hasChunk = try autoreleasepool {
                guard let chunk = try reader.read(upToCount: 256 * 1024), !chunk.isEmpty else { return false }
                try handle.write(contentsOf: chunk)
                currentOffset += UInt64(chunk.count)
                return true
            }
            if !hasChunk { break }
        }
        records.append(ZipCentralRecord(
            name: name, method: 0, crc32: crc32Val,
            compressedSize: fileSize, uncompressedSize: fileSize,
            localHeaderOffset: localOffset
        ))
    }

    func finish() throws {
        guard !finalized else { return }
        finalized = true
        let cdOffset = currentOffset
        var cdSize: UInt64 = 0

        for rec in records {
            let nameData = Data(rec.name.utf8)
            let needsZip64 = rec.compressedSize >= 0xFFFF_FFFF
                || rec.uncompressedSize >= 0xFFFF_FFFF
                || rec.localHeaderOffset >= 0xFFFF_FFFF
            var extra = Data()
            if needsZip64 {
                extra.appendLE16(0x0001)
                extra.appendLE16(24)
                extra.appendLE64(rec.uncompressedSize)
                extra.appendLE64(rec.compressedSize)
                extra.appendLE64(rec.localHeaderOffset)
            }

            var header = Data(capacity: 46 + nameData.count + extra.count)
            header.appendLE32(0x0201_4B50) // Central file header signature
            header.appendLE16(needsZip64 ? 45 : 20) // Version made by
            header.appendLE16(needsZip64 ? 45 : 20) // Version needed
            header.appendLE16(0x0800) // UTF-8 filename flag
            header.appendLE16(rec.method)
            header.appendLE16(0) // mod time
            header.appendLE16(0x5421) // mod date
            header.appendLE32(rec.crc32)
            header.appendLE32(needsZip64 ? 0xFFFF_FFFF : UInt32(rec.compressedSize))
            header.appendLE32(needsZip64 ? 0xFFFF_FFFF : UInt32(rec.uncompressedSize))
            header.appendLE16(UInt16(nameData.count))
            header.appendLE16(UInt16(extra.count))
            header.appendLE16(0) // comment len
            header.appendLE16(0) // disk number
            header.appendLE16(0) // internal attrs
            header.appendLE32(0) // external attrs
            header.appendLE32(needsZip64 ? 0xFFFF_FFFF : UInt32(rec.localHeaderOffset))
            header.append(nameData)
            header.append(extra)
            try handle.write(contentsOf: header)
            cdSize += UInt64(header.count)
            currentOffset += UInt64(header.count)
        }

        let needsZip64EOCD = records.count >= 0xFFFF || cdSize >= 0xFFFF_FFFF || cdOffset >= 0xFFFF_FFFF
        if needsZip64EOCD {
            let zip64EOCDOffset = currentOffset
            var z64 = Data(capacity: 56)
            z64.appendLE32(0x0606_4B50)
            z64.appendLE64(44)
            z64.appendLE16(45)
            z64.appendLE16(45)
            z64.appendLE32(0)
            z64.appendLE32(0)
            z64.appendLE64(UInt64(records.count))
            z64.appendLE64(UInt64(records.count))
            z64.appendLE64(cdSize)
            z64.appendLE64(cdOffset)
            try handle.write(contentsOf: z64)
            currentOffset += UInt64(z64.count)

            var loc = Data(capacity: 20)
            loc.appendLE32(0x0706_4B50)
            loc.appendLE32(0)
            loc.appendLE64(zip64EOCDOffset)
            loc.appendLE32(1)
            try handle.write(contentsOf: loc)
            currentOffset += UInt64(loc.count)
        }

        var eocd = Data(capacity: 22)
        eocd.appendLE32(0x0605_4B50)
        eocd.appendLE16(0)
        eocd.appendLE16(0)
        eocd.appendLE16(records.count >= 0xFFFF ? 0xFFFF : UInt16(records.count))
        eocd.appendLE16(records.count >= 0xFFFF ? 0xFFFF : UInt16(records.count))
        eocd.appendLE32(cdSize >= 0xFFFF_FFFF ? 0xFFFF_FFFF : UInt32(cdSize))
        eocd.appendLE32(cdOffset >= 0xFFFF_FFFF ? 0xFFFF_FFFF : UInt32(cdOffset))
        eocd.appendLE16(0)
        try handle.write(contentsOf: eocd)
        try handle.synchronize()
        try handle.close()
    }

    private func writeLocalHeader(name: String, method: UInt16, crc: UInt32,
                                  compressedSize: UInt64, uncompressedSize: UInt64) throws {
        let nameData = Data(name.utf8)
        let needsZip64 = compressedSize >= 0xFFFF_FFFF || uncompressedSize >= 0xFFFF_FFFF
        var extra = Data()
        if needsZip64 {
            extra.appendLE16(0x0001)
            extra.appendLE16(16)
            extra.appendLE64(uncompressedSize)
            extra.appendLE64(compressedSize)
        }
        var header = Data(capacity: 30 + nameData.count + extra.count)
        header.appendLE32(0x0403_4B50)
        header.appendLE16(needsZip64 ? 45 : 20)
        header.appendLE16(0x0800) // UTF-8
        header.appendLE16(method)
        header.appendLE16(0)
        header.appendLE16(0x5421)
        header.appendLE32(crc)
        header.appendLE32(needsZip64 ? 0xFFFF_FFFF : UInt32(compressedSize))
        header.appendLE32(needsZip64 ? 0xFFFF_FFFF : UInt32(uncompressedSize))
        header.appendLE16(UInt16(nameData.count))
        header.appendLE16(UInt16(extra.count))
        header.append(nameData)
        header.append(extra)
        try handle.write(contentsOf: header)
        currentOffset += UInt64(header.count)
    }

    static func crc32(of data: Data) -> UInt32 {
        let value = data.withUnsafeBytes { raw -> uLong in
            guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return 0 }
            return zlib.crc32_z(0, base, data.count)
        }
        return UInt32(value & 0xFFFF_FFFF)
    }

    static func deflateRaw(_ input: Data) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED,
            -MAX_WBITS, MAX_MEM_LEVEL, Z_DEFAULT_STRATEGY,
            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { throw ZipArchiveError.compressionFailed(initStatus) }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        return try input.withUnsafeBytes { rawInput in
            stream.next_in = UnsafeMutablePointer(mutating: rawInput.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            while true {
                let status: Int32 = buffer.withUnsafeMutableBytes { rawOut in
                    stream.next_out = rawOut.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 { output.append(contentsOf: buffer[0..<produced]) }
                if status == Z_STREAM_END { break }
                if status != Z_OK && status != Z_BUF_ERROR {
                    throw ZipArchiveError.compressionFailed(status)
                }
            }
            return output
        }
    }
}

final class ZipArchiveReader {
    private let handle: FileHandle
    private var entries: [String: ZipCentralRecord] = [:]
    private var centralDirectoryOffset: UInt64 = 0
    private(set) var entryNames: [String] = []

    init(url: URL) throws {
        self.handle = try FileHandle(forReadingFrom: url)
        try parseCentralDirectory()
    }

    deinit {
        try? handle.close()
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func readEntry(named name: String) throws -> Data {
        guard let rec = entries[name] else { throw ZipArchiveError.entryNotFound(name) }
        guard let uncompressedSize = Int(exactly: rec.uncompressedSize) else {
            throw ZipArchiveError.invalidArchive("invalid uncompressed size for \(name)")
        }
        let compressed = try readCompressedBytes(for: rec)
        let data: Data
        switch rec.method {
        case 0:
            data = compressed
        case 8:
            data = try Self.inflateRaw(compressed, expectedSize: uncompressedSize)
        default:
            throw ZipArchiveError.invalidArchive("unsupported method \(rec.method) for \(name)")
        }
        guard data.count == uncompressedSize else {
            throw ZipArchiveError.invalidArchive("incorrect size for \(name)")
        }
        let actualCRC = ZipArchiveWriter.crc32(of: data)
        guard actualCRC == rec.crc32 else { throw ZipArchiveError.crcMismatch(name) }
        return data
    }

    private func readCompressedBytes(for rec: ZipCentralRecord) throws -> Data {
        guard rec.localHeaderOffset <= centralDirectoryOffset,
              centralDirectoryOffset - rec.localHeaderOffset >= 30 else {
            throw ZipArchiveError.invalidArchive("entry header is outside the archive")
        }
        try handle.seek(toOffset: rec.localHeaderOffset)
        let localHeader = try handle.read(upToCount: 30) ?? Data()
        guard localHeader.count == 30, localHeader.readLE32(at: 0) == 0x0403_4B50 else {
            throw ZipArchiveError.invalidArchive("bad local header for \(rec.name)")
        }
        let nameLen = UInt64(localHeader.readLE16(at: 26))
        let extraLen = UInt64(localHeader.readLE16(at: 28))
        let headerLength = 30 + nameLen + extraLen
        guard headerLength <= centralDirectoryOffset - rec.localHeaderOffset,
              rec.compressedSize <= centralDirectoryOffset - rec.localHeaderOffset - headerLength,
              let length = Int(exactly: rec.compressedSize) else {
            throw ZipArchiveError.invalidArchive("entry data is outside the archive")
        }
        try handle.seek(toOffset: rec.localHeaderOffset + headerLength)
        let payload = try handle.read(upToCount: length) ?? Data()
        guard UInt64(payload.count) == rec.compressedSize else {
            throw ZipArchiveError.invalidArchive("truncated entry \(rec.name)")
        }
        return payload
    }

    private func parseCentralDirectory() throws {
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else { throw ZipArchiveError.invalidArchive("file too small") }
        let searchLen = min(fileSize, 65_557)
        let searchStart = fileSize - searchLen
        try handle.seek(toOffset: searchStart)
        let tail = try handle.read(upToCount: Int(searchLen)) ?? Data()

        var eocdPosInTail: Int?
        if tail.count >= 22 {
            for i in stride(from: tail.count - 22, through: 0, by: -1) {
                if tail[i] == 0x50, tail[i + 1] == 0x4B, tail[i + 2] == 0x05, tail[i + 3] == 0x06 {
                    let commentLen = Int(tail.readLE16(at: i + 20))
                    if i + 22 + commentLen == tail.count {
                        eocdPosInTail = i
                        break
                    }
                }
            }
        }
        guard let eocdIdx = eocdPosInTail else {
            throw ZipArchiveError.invalidArchive("missing EOCD")
        }

        var cdSize = UInt64(tail.readLE32(at: eocdIdx + 12))
        var cdOffset = UInt64(tail.readLE32(at: eocdIdx + 16))

        let eocdFileOffset = searchStart + UInt64(eocdIdx)
        var directoryLimit = eocdFileOffset
        if eocdFileOffset >= 20 {
            try handle.seek(toOffset: eocdFileOffset - 20)
            let locator = try handle.read(upToCount: 20) ?? Data()
            if locator.count == 20, locator.readLE32(at: 0) == 0x0706_4B50 {
                let z64Offset = locator.readLE64(at: 8)
                guard z64Offset <= eocdFileOffset - 20, eocdFileOffset - 20 - z64Offset >= 56 else {
                    throw ZipArchiveError.invalidArchive("invalid ZIP64 directory location")
                }
                try handle.seek(toOffset: z64Offset)
                let z64 = try handle.read(upToCount: 56) ?? Data()
                guard z64.count == 56, z64.readLE32(at: 0) == 0x0606_4B50 else {
                    throw ZipArchiveError.invalidArchive("missing ZIP64 directory")
                }
                cdSize = z64.readLE64(at: 40)
                cdOffset = z64.readLE64(at: 48)
                directoryLimit = z64Offset
            }
        }

        guard cdOffset <= directoryLimit, cdSize <= directoryLimit - cdOffset,
              let directoryLength = Int(exactly: cdSize) else {
            throw ZipArchiveError.invalidArchive("central directory is outside the archive")
        }
        centralDirectoryOffset = cdOffset
        try handle.seek(toOffset: cdOffset)
        let cdData = try handle.read(upToCount: directoryLength) ?? Data()
        guard UInt64(cdData.count) == cdSize else {
            throw ZipArchiveError.invalidArchive("truncated central directory")
        }

        var cursor = 0
        while cursor < cdData.count {
            guard cdData.count - cursor >= 46, cdData.readLE32(at: cursor) == 0x0201_4B50 else {
                throw ZipArchiveError.invalidArchive("invalid central directory signature")
            }
            let method = cdData.readLE16(at: cursor + 10)
            let crc = cdData.readLE32(at: cursor + 16)
            var compSize = UInt64(cdData.readLE32(at: cursor + 20))
            var uncompSize = UInt64(cdData.readLE32(at: cursor + 24))
            let nameLen = Int(cdData.readLE16(at: cursor + 28))
            let extraLen = Int(cdData.readLE16(at: cursor + 30))
            let commentLen = Int(cdData.readLE16(at: cursor + 32))
            var localOffset = UInt64(cdData.readLE32(at: cursor + 42))

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLen
            let nextCursor = extraStart + extraLen + commentLen
            guard nextCursor <= cdData.count else {
                throw ZipArchiveError.invalidArchive("central directory entry overflows")
            }
            let name = String(decoding: cdData[nameStart..<extraStart], as: UTF8.self)
            let extraData = Data(cdData[extraStart..<(extraStart + extraLen)])
            if compSize == 0xFFFF_FFFF || uncompSize == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                Self.parseZip64Extra(extraData, uncompSize: &uncompSize, compSize: &compSize, localOffset: &localOffset)
            }

            let rec = ZipCentralRecord(
                name: name, method: method, crc32: crc,
                compressedSize: compSize, uncompressedSize: uncompSize,
                localHeaderOffset: localOffset
            )
            guard entries[name] == nil else {
                throw ZipArchiveError.invalidArchive("duplicate archive entry")
            }
            entries[name] = rec
            entryNames.append(name)
            cursor = nextCursor
        }
    }

    private static func parseZip64Extra(_ data: Data, uncompSize: inout UInt64,
                                        compSize: inout UInt64, localOffset: inout UInt64) {
        var pos = 0
        while pos + 4 <= data.count {
            let tag = data.readLE16(at: pos)
            let size = Int(data.readLE16(at: pos + 2))
            let bodyStart = pos + 4
            guard bodyStart + size <= data.count else { return }
            if tag == 0x0001 {
                var off = bodyStart
                if uncompSize == 0xFFFF_FFFF, off + 8 <= bodyStart + size {
                    uncompSize = data.readLE64(at: off); off += 8
                }
                if compSize == 0xFFFF_FFFF, off + 8 <= bodyStart + size {
                    compSize = data.readLE64(at: off); off += 8
                }
                if localOffset == 0xFFFF_FFFF, off + 8 <= bodyStart + size {
                    localOffset = data.readLE64(at: off)
                }
                return
            }
            pos = bodyStart + size
        }
    }

    static func inflateRaw(_ input: Data, expectedSize: Int) throws -> Data {
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { throw ZipArchiveError.compressionFailed(initStatus) }
        defer { inflateEnd(&stream) }

        guard expectedSize >= 0, !input.isEmpty, let inputCount = uInt(exactly: input.count) else {
            throw ZipArchiveError.invalidArchive("invalid compressed entry size")
        }
        var output = Data()
        if expectedSize > 0 && expectedSize < 64 * 1024 * 1024 {
            output.reserveCapacity(expectedSize)
        }
        let chunkSize = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        return try input.withUnsafeBytes { rawInput in
            stream.next_in = UnsafeMutablePointer(mutating: rawInput.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = inputCount
            while true {
                let remainingInput = stream.avail_in
                let status: Int32 = buffer.withUnsafeMutableBytes { rawOut in
                    stream.next_out = rawOut.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                guard produced <= expectedSize - output.count else {
                    throw ZipArchiveError.invalidArchive("decompressed entry exceeds its recorded size")
                }
                if produced > 0 { output.append(contentsOf: buffer[0..<produced]) }
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0 else {
                        throw ZipArchiveError.invalidArchive("unexpected data after compressed entry")
                    }
                    break
                }
                guard status == Z_OK, produced > 0 || stream.avail_in < remainingInput else {
                    throw ZipArchiveError.compressionFailed(status)
                }
            }
            return output
        }
    }
}

private extension Data {
    mutating func appendLE16(_ v: UInt16) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE32(_ v: UInt32) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE64(_ v: UInt64) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readLE16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readLE32(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }

    func readLE64(at offset: Int) -> UInt64 {
        UInt64(readLE32(at: offset)) | (UInt64(readLE32(at: offset + 4)) << 32)
    }
}
