import Foundation
import Darwin

/// Replaces session ids in bytes in one pass. Ids are 36-character lowercase UUIDs, and a new id
/// has the same length as the old one, so replacement happens in place.
public struct IdMapper: Sendable {
    /// Old bare uuid to new bare uuid (the `local_` prefix is left where it is).
    let map: [String: [UInt8]]

    /// Pairs of old and new ids, with or without the `local_` prefix.
    public init(pairs: [(String, String)]) {
        var m: [String: [UInt8]] = [:]
        for (old, new) in pairs {
            let o = Self.bare(old), n = Self.bare(new)
            if o.utf8.count == 36, n.utf8.count == 36 { m[o] = Array(n.utf8) }
        }
        map = m
    }

    static func bare(_ id: String) -> String { id.hasPrefix("local_") ? String(id.dropFirst(6)) : id }

    static let hex: [Bool] = (0..<256).map { b in (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66) }

    /// Replaces every mapped id in the buffer. Returns how many were replaced.
    @discardableResult
    public func replace(in data: inout Data) -> Int {
        if map.isEmpty { return 0 }
        var count = 0
        data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let n = raw.count
            var pos = 0
            Self.hex.withUnsafeBufferPointer { hexTable in
                while pos + 36 <= n {
                    let from = pos + 8
                    guard let hit = memchr(base + from, 0x2D, n - from) else { break }
                    let dash = base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                    let start = dash - 8
                    if start + 36 <= n, Self.isUUID(base + start, hexTable) {
                        let key = String(decoding: UnsafeBufferPointer(start: base + start, count: 36), as: UTF8.self)
                        if let new = map[key] {
                            new.withUnsafeBufferPointer { memcpy(base + start, $0.baseAddress!, 36) }
                            count += 1
                        }
                        pos = start + 36
                    } else {
                        pos = dash - 7
                    }
                }
            }
        }
        return count
    }

    static func isUUID(_ p: UnsafeMutablePointer<UInt8>, _ hexTable: UnsafeBufferPointer<Bool>) -> Bool {
        if p[8] != 0x2D || p[13] != 0x2D || p[18] != 0x2D || p[23] != 0x2D { return false }
        for i in 0..<36 where i != 8 && i != 13 && i != 18 && i != 23 {
            if !hexTable[Int(p[i])] { return false }
        }
        return true
    }

    public func replace(in text: String) -> String {
        var d = Data(text.utf8)
        replace(in: &d)
        return String(decoding: d, as: UTF8.self)
    }
}
