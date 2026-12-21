import Compression
import Foundation

/// A read-only zip reader that works entirely in memory (EPUBs are zips).
/// Nothing is ever extracted to disk.
final class ZipArchive: @unchecked Sendable {
    enum ZipError: Error {
        case notAZip
        case corrupt
        case unsupportedMethod
    }

    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let data: Data
    private(set) var entries: [String: Entry] = [:]
    private var cache: [String: Data] = [:]
    private let lock = NSLock()

    init(data: Data) throws {
        self.data = data
        try readCentralDirectory()
    }

    private func u16(_ offset: Int) throws -> Int {
        guard offset >= 0, offset + 2 <= data.count else { throw ZipError.corrupt }
        let i = data.startIndex + offset
        return Int(data[i]) | Int(data[i + 1]) << 8
    }

    private func u32(_ offset: Int) throws -> Int {
        guard offset >= 0, offset + 4 <= data.count else { throw ZipError.corrupt }
        let i = data.startIndex + offset
        return Int(data[i]) | Int(data[i + 1]) << 8 | Int(data[i + 2]) << 16 | Int(data[i + 3]) << 24
    }

    private func readCentralDirectory() throws {
        guard data.count >= 22 else { throw ZipError.notAZip }
        // Find the end-of-central-directory record (it may be followed by a comment).
        var eocd = -1
        let lowest = max(0, data.count - 22 - 0xFFFF)
        var p = data.count - 22
        while p >= lowest {
            if try u32(p) == 0x0605_4B50 { eocd = p; break }
            p -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }

        let count = try u16(eocd + 10)
        var offset = try u32(eocd + 16)
        for _ in 0..<count {
            guard try u32(offset) == 0x0201_4B50 else { throw ZipError.corrupt }
            let method = try u16(offset + 10)
            let compressed = try u32(offset + 20)
            let uncompressed = try u32(offset + 24)
            let nameLength = try u16(offset + 28)
            let extraLength = try u16(offset + 30)
            let commentLength = try u16(offset + 32)
            let local = try u32(offset + 42)
            let nameStart = data.startIndex + offset + 46
            guard offset + 46 + nameLength <= data.count else { throw ZipError.corrupt }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            if !name.hasSuffix("/") {
                entries[name] = Entry(name: name, method: UInt16(method), compressedSize: compressed,
                                      uncompressedSize: uncompressed, localHeaderOffset: local)
            }
            offset += 46 + nameLength + extraLength + commentLength
        }
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func data(for name: String) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[name] { return hit }
        guard let entry = entries[name] else { return nil }

        let header = entry.localHeaderOffset
        guard try u32(header) == 0x0403_4B50 else { throw ZipError.corrupt }
        let start = header + 30 + (try u16(header + 26)) + (try u16(header + 28))
        guard start + entry.compressedSize <= data.count else { throw ZipError.corrupt }
        let raw = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + entry.compressedSize))

        let result: Data
        switch entry.method {
        case 0:
            result = raw
        case 8:
            result = try Self.inflate(raw, expectedSize: entry.uncompressedSize)
        default:
            throw ZipError.unsupportedMethod
        }
        // Keep small text resources in memory for quick page changes.
        if result.count < 2_000_000 { cache[name] = result }
        return result
    }

    /// Raw DEFLATE (RFC 1951) via the Compression framework, into memory.
    static func inflate(_ input: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }
        guard !input.isEmpty else { throw ZipError.corrupt }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, expectedSize, s, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw ZipError.corrupt }
        return output
    }
}
