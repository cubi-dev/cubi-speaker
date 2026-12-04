import Foundation

public enum ShairportBackend: Sendable {
    case stdout, ao
}

public struct ShairportOptions: Equatable, Sendable {
    public var name: String
    public var password: String
    public var startingVolumeDB: Double
    public var allowTakeover: Bool
    public var pipePath: String
    public var backend: ShairportBackend
    /// False only for a known Shairport Sync version below 5.6.0.
    public var expandsEnvironment: Bool = true

    public init(name: String, password: String, startingVolumeDB: Double, allowTakeover: Bool,
                pipePath: String, backend: ShairportBackend, expandsEnvironment: Bool = true) {
        self.name = name
        self.password = password
        self.startingVolumeDB = startingVolumeDB
        self.allowTakeover = allowTakeover
        self.pipePath = pipePath
        self.backend = backend
        self.expandsEnvironment = expandsEnvironment
    }
}

public enum ShairportConfigRenderer {
    public static func escape(_ value: String, expandsEnvironment: Bool) -> String {
        var escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
        if expandsEnvironment {
            escaped = escaped.replacingOccurrences(of: "${", with: "$${")
        }
        return escaped
    }

    /// Groups and key order follow the design spec's "Config rendering" section.
    public static func render(_ options: ShairportOptions) -> String {
        let expands = options.expandsEnvironment
        let usesStdout = isStdout(options.backend)
        let volume = volumeText(options.startingVolumeDB)

        var lines = ["general = {"]
        lines.append("  name = \"\(escape(options.name, expandsEnvironment: expands))\";")
        if !options.password.isEmpty {
            lines.append("  password = \"\(escape(options.password, expandsEnvironment: expands))\";")
        }
        lines.append("  output_backend = \"\(usesStdout ? "stdout" : "ao")\";")
        lines.append("  default_airplay_volume = \(volume);")
        if usesStdout {
            lines.append("  audio_backend_buffer_desired_length_in_seconds = 0.1;")
        }
        lines.append("};")

        if usesStdout {
            lines.append(contentsOf: [
                "stdout = {",
                "  output_rate = 44100;",
                "  output_format = \"S16_LE\";",
                "  output_channels = 2;",
                "};",
            ])
        }

        lines.append(contentsOf: [
            "sessioncontrol = {",
            "  allow_session_interruption = \"\(options.allowTakeover ? "yes" : "no")\";",
            "};",
            "metadata = {",
            "  enabled = \"yes\";",
            "  include_cover_art = \"yes\";",
            "  pipe_name = \"\(escape(options.pipePath, expandsEnvironment: expands))\";",
            "};",
        ])

        return lines.joined(separator: "\n") + "\n"
    }

    /// Clamped to -30.0...0.0 with one decimal. `String(format:)` ignores the locale,
    /// so a Vietnamese locale cannot produce a comma.
    static func volumeText(_ decibels: Double) -> String {
        String(format: "%.1f", min(max(decibels, -30), 0))
    }

    private static func isStdout(_ backend: ShairportBackend) -> Bool {
        switch backend {
        case .stdout: true
        case .ao: false
        }
    }
}
