import CryptoKit
import Foundation

/// The `.ghl` file format: a book sealed with AES-GCM in 1 MB chunks.
///
///     "GHL1" | chunkSize u32 | plainLength u64 | chunkCount u32
///     repeated: sealedLength u32 | nonce(12) ciphertext tag(16)
///
/// Every chunk has its own random nonce. The chunk index, the chunk count
/// and the total length are authenticated with each chunk, so chunks cannot
/// be reordered, dropped or truncated without the file failing to open.
enum BookCipher {
    enum CipherError: Error {
        case badFormat
        case sealFailed
    }

    private static let magic = Data("GHL1".utf8)

    static func encrypt(_ plain: Data, key: SymmetricKey, chunkSize: Int = AppConfig.encryptionChunkSize) throws -> Data {
        let total = plain.count
        let count = max(1, (total + chunkSize - 1) / chunkSize)
        var out = Data()
        out.reserveCapacity(total + count * 32 + 24)
        out.append(magic)
        out.appendBE(UInt32(chunkSize))
        out.appendBE(UInt64(total))
        out.appendBE(UInt32(count))

        let start = plain.startIndex
        for index in 0..<count {
            let lo = start + index * chunkSize
            let hi = min(lo + chunkSize, start + total)
            let chunk = plain[lo..<hi]
            let box = try AES.GCM.seal(chunk, using: key, nonce: AES.GCM.Nonce(),
                                       authenticating: aad(index: index, count: count, total: total))
            guard let combined = box.combined else { throw CipherError.sealFailed }
            out.appendBE(UInt32(combined.count))
            out.append(combined)
        }
        return out
    }

    static func decrypt(_ sealed: Data, key: SymmetricKey) throws -> Data {
        var reader = ByteReader(data: sealed)
        guard try reader.read(4) == magic else { throw CipherError.badFormat }
        _ = try reader.u32()
        let total = Int(try reader.u64())
        let count = Int(try reader.u32())
        guard count > 0, count < 1_000_000 else { throw CipherError.badFormat }

        var out = Data()
        out.reserveCapacity(total)
        for index in 0..<count {
            let length = Int(try reader.u32())
            let box = try AES.GCM.SealedBox(combined: try reader.read(length))
            out.append(try AES.GCM.open(box, using: key, authenticating: aad(index: index, count: count, total: total)))
        }
        guard out.count == total, reader.isAtEnd else { throw CipherError.badFormat }
        return out
    }

    private static func aad(index: Int, count: Int, total: Int) -> Data {
        var d = Data("GHL1".utf8)
        d.appendBE(UInt32(index))
        d.appendBE(UInt32(count))
        d.appendBE(UInt64(total))
        return d
    }
}

private struct ByteReader {
    let data: Data
    var offset = 0

    var isAtEnd: Bool { offset == data.count }

    mutating func read(_ n: Int) throws -> Data {
        guard n >= 0, offset + n <= data.count else { throw BookCipher.CipherError.badFormat }
        let start = data.startIndex + offset
        offset += n
        return data.subdata(in: start..<(start + n))
    }

    mutating func u32() throws -> UInt32 {
        try read(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    mutating func u64() throws -> UInt64 {
        try read(8).reduce(0) { ($0 << 8) | UInt64($1) }
    }
}

extension Data {
    mutating func appendBE(_ v: UInt32) {
        append(contentsOf: [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)])
    }

    mutating func appendBE(_ v: UInt64) {
        appendBE(UInt32(v >> 32 & 0xffff_ffff))
        appendBE(UInt32(v & 0xffff_ffff))
    }
}
