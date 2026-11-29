import Foundation

/// Zigzag varints, shared by the series and track codecs. Reading throws on corrupt bytes instead of trapping.
enum VarintCodec {
    struct Corrupt: Error {}

    static func zigzag(_ value: Int64) -> UInt64 { UInt64(bitPattern: (value << 1) ^ (value >> 63)) }
    static func unzigzag(_ value: UInt64) -> Int64 { Int64(bitPattern: value >> 1) ^ -Int64(bitPattern: value & 1) }

    static func append(_ value: UInt64, to bytes: inout [UInt8]) {
        var value = value
        while value >= 0x80 {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(value))
    }

    static func read(_ bytes: [UInt8], _ index: inout Int) throws -> UInt64 {
        var value: UInt64 = 0, shift: UInt64 = 0
        while true {
            guard index < bytes.count, shift < 64 else { throw Corrupt() }
            let byte = bytes[index]
            index += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 { return value }
            shift += 7
        }
    }

    /// `value` plus the next delta.
    static func adding(_ value: Int64, _ bytes: [UInt8], _ index: inout Int) throws -> Int64 {
        try sum(value, unzigzag(try read(bytes, &index)))
    }

    static func sum(_ value: Int64, _ delta: Int64) throws -> Int64 {
        let (sum, overflow) = value.addingReportingOverflow(delta)
        guard !overflow else { throw Corrupt() }
        return sum
    }

    /// Room for `count` items, never more than the bytes could hold.
    static func capacity(_ count: UInt64, bytes: Int) -> Int { Int(min(count, UInt64(bytes))) }
}
