import Foundation

/// A small reader for .zip archives, enough to open a downloaded data file without leaving the app.
/// Handles stored and deflated entries; not encrypted or Zip64 archives.
public enum Zip {
    public enum Failure: Error, Equatable { case notAZip, unsupported, corrupt }

    public static func isZip(_ data: Data) -> Bool {
        data.count >= 4 && data.prefix(4).elementsEqual([0x50, 0x4B, 0x03, 0x04])
    }

    /// Every file in the archive, in directory order.
    public static func files(in data: Data, limit: Int = 64 << 20) throws -> [(name: String, contents: Data)] {
        let b = [UInt8](data)
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 2 <= b.count else { throw Failure.corrupt }
            return Int(b[i]) | Int(b[i + 1]) << 8
        }
        func u32(_ i: Int) throws -> Int {
            guard i >= 0, i + 4 <= b.count else { throw Failure.corrupt }
            return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
        }
        // The directory is at the end; search back past any archive comment.
        guard b.count >= 22 else { throw Failure.notAZip }
        var end = b.count - 22
        let stop = max(0, b.count - 22 - 65_535)
        while end >= stop, !(b[end] == 0x50 && b[end + 1] == 0x4B && b[end + 2] == 0x05 && b[end + 3] == 0x06) { end -= 1 }
        guard end >= stop else { throw Failure.notAZip }
        let count = try u16(end + 10)
        var at = try u32(end + 16)
        var out: [(String, Data)] = []
        for _ in 0..<count {
            guard try u32(at) == 0x0201_4B50 else { throw Failure.corrupt }
            let flags = try u16(at + 8), method = try u16(at + 10)
            let checksum = try u32(at + 16), packed = try u32(at + 20), size = try u32(at + 24)
            let nameLength = try u16(at + 28), extra = try u16(at + 30), comment = try u16(at + 32)
            let local = try u32(at + 42)
            guard at + 46 + nameLength <= b.count else { throw Failure.corrupt }
            let name = String(decoding: b[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            at += 46 + nameLength + extra + comment
            if name.hasSuffix("/") { continue }
            guard flags & 1 == 0, packed != 0xFFFF_FFFF, size != 0xFFFF_FFFF else { throw Failure.unsupported }
            guard size <= limit else { throw Failure.unsupported }
            guard try u32(local) == 0x0403_4B50 else { throw Failure.corrupt }
            let start = local + 30 + (try u16(local + 26)) + (try u16(local + 28))
            guard start >= 0, start + packed <= b.count else { throw Failure.corrupt }
            let body = Array(b[start..<(start + packed)])
            let contents: [UInt8]
            switch method {
            case 0: contents = body
            case 8: contents = try Inflate.run(body, limit: limit)
            default: throw Failure.unsupported
            }
            guard contents.count == size, crc32(contents) == checksum else { throw Failure.corrupt }
            out.append((name, Data(contents)))
        }
        return out
    }
}

extension Zip {
    private static let crcTable: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    /// The checksum every zip entry carries, so a damaged download is refused instead of misread.
    static func crc32(_ bytes: [UInt8]) -> Int {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return Int(c ^ 0xFFFF_FFFF)
    }
}

/// Decompresses a raw DEFLATE stream (RFC 1951).
enum Inflate {
    private struct Table {
        var count = [Int](repeating: 0, count: 16)
        var symbol: [Int]

        init(lengths: [Int]) throws {
            symbol = [Int](repeating: 0, count: lengths.count)
            for l in lengths { count[l] += 1 }
            count[0] = 0
            var left = 1
            for len in 1...15 {
                left = left * 2 - count[len]
                if left < 0 { throw Zip.Failure.corrupt }
            }
            var offsets = [Int](repeating: 0, count: 16)
            for len in 1..<15 { offsets[len + 1] = offsets[len] + count[len] }
            for (s, l) in lengths.enumerated() where l != 0 {
                symbol[offsets[l]] = s
                offsets[l] += 1
            }
        }
    }

    private struct Reader {
        let input: [UInt8]
        var position = 0
        var buffer = 0
        var held = 0

        mutating func bits(_ n: Int) throws -> Int {
            while held < n {
                guard position < input.count else { throw Zip.Failure.corrupt }
                buffer |= Int(input[position]) << held
                position += 1
                held += 8
            }
            let value = buffer & ((1 << n) - 1)
            buffer >>= n
            held -= n
            return value
        }

        mutating func symbol(_ t: Table) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1...15 {
                code |= try bits(1)
                let count = t.count[len]
                if code - count < first { return t.symbol[index + (code - first)] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Zip.Failure.corrupt
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                   4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    static func run(_ input: [UInt8], limit: Int) throws -> [UInt8] {
        var r = Reader(input: input)
        var out: [UInt8] = []
        var last = false
        while !last {
            last = try r.bits(1) == 1
            switch try r.bits(2) {
            case 0:
                r.buffer = 0
                r.held = 0
                guard r.position + 4 <= input.count else { throw Zip.Failure.corrupt }
                let n = Int(input[r.position]) | Int(input[r.position + 1]) << 8
                let check = Int(input[r.position + 2]) | Int(input[r.position + 3]) << 8
                guard n == (~check & 0xFFFF), r.position + 4 + n <= input.count, out.count + n <= limit else { throw Zip.Failure.corrupt }
                out.append(contentsOf: input[(r.position + 4)..<(r.position + 4 + n)])
                r.position += 4 + n
            case 1:
                var lengths = [Int](repeating: 8, count: 288)
                for i in 144..<256 { lengths[i] = 9 }
                for i in 256..<280 { lengths[i] = 7 }
                try codes(&r, &out, try Table(lengths: lengths), try Table(lengths: [Int](repeating: 5, count: 30)), limit)
            case 2:
                let nlen = try r.bits(5) + 257, ndist = try r.bits(5) + 1, ncode = try r.bits(4) + 4
                guard nlen <= 286, ndist <= 30 else { throw Zip.Failure.corrupt }
                var meta = [Int](repeating: 0, count: 19)
                for i in 0..<ncode { meta[order[i]] = try r.bits(3) }
                let metaTable = try Table(lengths: meta)
                var lengths: [Int] = []
                while lengths.count < nlen + ndist {
                    let s = try r.symbol(metaTable)
                    if s < 16 {
                        lengths.append(s)
                    } else {
                        var value = 0, times = 0
                        if s == 16 {
                            guard let previous = lengths.last else { throw Zip.Failure.corrupt }
                            value = previous
                            times = 3 + (try r.bits(2))
                        } else if s == 17 {
                            times = 3 + (try r.bits(3))
                        } else {
                            times = 11 + (try r.bits(7))
                        }
                        guard lengths.count + times <= nlen + ndist else { throw Zip.Failure.corrupt }
                        lengths.append(contentsOf: [Int](repeating: value, count: times))
                    }
                }
                guard lengths[256] != 0 else { throw Zip.Failure.corrupt }
                try codes(&r, &out, try Table(lengths: Array(lengths[..<nlen])), try Table(lengths: Array(lengths[nlen...])), limit)
            default:
                throw Zip.Failure.corrupt
            }
        }
        return out
    }

    private static func codes(_ r: inout Reader, _ out: inout [UInt8], _ lit: Table, _ dist: Table, _ limit: Int) throws {
        while true {
            let s = try r.symbol(lit)
            if s < 256 {
                out.append(UInt8(s))
            } else if s == 256 {
                return
            } else {
                guard s - 257 < 29 else { throw Zip.Failure.corrupt }
                let length = lengthBase[s - 257] + (try r.bits(lengthExtra[s - 257]))
                let d = try r.symbol(dist)
                guard d < 30 else { throw Zip.Failure.corrupt }
                let back = distBase[d] + (try r.bits(distExtra[d]))
                guard back <= out.count else { throw Zip.Failure.corrupt }
                var from = out.count - back
                for _ in 0..<length {
                    out.append(out[from])
                    from += 1
                }
            }
            if out.count > limit { throw Zip.Failure.unsupported }
        }
    }
}
