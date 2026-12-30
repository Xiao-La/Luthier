import Compression
import Foundation

/// Just enough of ZIP to open an EPUB: stored and deflated entries.
struct ZipArchive {
    struct Problem: LocalizedError { var errorDescription: String? }
    private struct Entry { let method: Int, packed: Int, size: Int, offset: Int }
    private let data: Data
    private var entries: [String: Entry] = [:]
    private static let limit = 200 << 20

    init(_ source: Data) throws {
        data = Data(source)
        let broken = Problem(errorDescription: String(localized: "This file isn’t a readable EPUB."))
        // The directory's address is in a record at the end of the file, before an optional comment.
        guard data.count > 22,
              let end = stride(from: data.count - 22, through: max(0, data.count - 22 - 65535), by: -1).first(where: { u32($0) == 0x0605_4B50 })
        else { throw broken }
        var p = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard p + 46 <= data.count, u32(p) == 0x0201_4B50 else { throw broken }
            let name = u16(p + 28), next = p + 46 + name + u16(p + 30) + u16(p + 32)
            guard next <= data.count else { throw broken }
            let path = String(decoding: data[p + 46..<p + 46 + name], as: UTF8.self)
            entries[path] = Entry(method: u16(p + 10), packed: u32(p + 20), size: u32(p + 24), offset: u32(p + 42))
            p = next
        }
    }

    func contains(_ path: String) -> Bool { entries[path] != nil }

    func read(_ path: String) throws -> Data {
        guard let e = entries[path] else { throw Problem(errorDescription: String(localized: "The EPUB is missing \(path).")) }
        let broken = Problem(errorDescription: String(localized: "The EPUB is damaged at \(path)."))
        guard e.offset + 30 <= data.count, e.size <= Self.limit else { throw broken }
        let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
        guard start + e.packed <= data.count else { throw broken }
        let packed = data.subdata(in: start..<start + e.packed)
        if e.method == 0 { return packed }
        guard e.method == 8, let out = Deflate.inflate(packed, size: e.size) else { throw broken }
        return out
    }

    private func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
    private func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
}

enum Deflate {
    /// Expands raw deflate data (no zlib header) of a known size.
    static func inflate(_ data: Data, size: Int) -> Data? {
        guard size > 0 else { return Data() }
        guard !data.isEmpty else { return nil }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { o in
            data.withUnsafeBytes { i in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size,
                                          i.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? out : nil
    }
}
