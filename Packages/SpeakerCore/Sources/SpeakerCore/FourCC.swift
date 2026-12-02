/// A four-character code such as `ssnc` or `pvol`, as used by Shairport Sync metadata.
///
/// `rawValue` stores the four ASCII bytes big-endian, so `FourCC("pvol").rawValue == 0x70766f6c`.
public struct FourCC: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt32

    /// Builds a code from exactly four ASCII characters. Anything else is a programmer error.
    public init(_ string: String) {
        let bytes = Array(string.utf8)
        precondition(bytes.count == 4 && bytes.allSatisfy { $0 < 0x80 },
                     "FourCC needs exactly 4 ASCII characters, got \"\(string)\"")
        rawValue = bytes.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    /// Parses 8 hex digits, as found in `<type>` and `<code>` elements. Returns nil for anything else.
    public init?(hex: String) {
        guard hex.utf8.count == 8, hex.utf8.allSatisfy(\.isHexDigit),
              let value = UInt32(hex, radix: 16) else { return nil }
        rawValue = value
    }

    public var description: String {
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: rawValue >> (24 - 8 * $0)) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

private extension UInt8 {
    var isHexDigit: Bool {
        (0x30...0x39).contains(self) || (0x41...0x46).contains(self) || (0x61...0x66).contains(self)
    }
}
