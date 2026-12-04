import Foundation

public struct SemVer: Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// Exactly three dot-separated non-negative integers. A sign, a missing
    /// component, or a fourth component makes it nil.
    public init?(_ s: String) {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap(Self.number)
        guard numbers.count == 3 else { return nil }
        major = numbers[0]
        minor = numbers[1]
        patch = numbers[2]
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    private static func number(_ part: Substring) -> Int? {
        guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(part)
    }
}

public struct ShairportBuild: Equatable, Sendable {
    public let version: SemVer
    public let features: Set<String>

    public static let minimumVersion = SemVer("5.5.2")!

    /// `shairport-sync -V` prints `5.6.3-FFmpeg-...-metadata-sysconfdir:/opt/...`.
    /// The first dash-separated part is the version; the rest are build features.
    /// A part containing a colon starts an option whose value is a path that can
    /// itself contain dashes (`.../shairport-sync`), so everything from that part
    /// onward is one item. Only the name before the colon is kept.
    public init?(versionString: String) {
        // Process output ends with a newline.
        let trimmed = versionString.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first, let version = SemVer(String(first)) else { return nil }
        var features: Set<String> = []
        for part in parts.dropFirst() {
            if let colon = part.firstIndex(of: ":") {
                let name = part[..<colon]
                if !name.isEmpty { features.insert(String(name)) }
                break
            }
            if !part.isEmpty { features.insert(String(part)) }
        }
        self.version = version
        self.features = features
    }

    public var meetsMinimum: Bool {
        version >= Self.minimumVersion
    }
}
