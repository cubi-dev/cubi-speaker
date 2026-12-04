import Foundation
import Testing
@testable import SpeakerCore

private let base = ShairportOptions(name: "Loa Mac cubi", password: "", startingVolumeDB: -24, allowTakeover: false,
                                    pipePath: "/x/metadata.pipe", backend: .stdout)

@Test func rendersRequiredKeys() {
    let c = ShairportConfigRenderer.render(base)
    for line in ["name = \"Loa Mac cubi\";", "output_backend = \"stdout\";", "default_airplay_volume = -24.0;",
                 "audio_backend_buffer_desired_length_in_seconds = 0.1;", "output_rate = 44100;",
                 "output_format = \"S16_LE\";", "output_channels = 2;", "allow_session_interruption = \"no\";",
                 "enabled = \"yes\";", "include_cover_art = \"yes\";", "pipe_name = \"/x/metadata.pipe\";"] {
        #expect(c.contains(line))
    }
    #expect(!c.contains("password"))
    #expect(!c.contains("dev"))
    #expect(!c.contains("latency_offset"))
}

@Test func groupsAndKeyOrderMatchSpec() {
    let expected = """
    general = {
      name = "Loa Mac cubi";
      output_backend = "stdout";
      default_airplay_volume = -24.0;
      audio_backend_buffer_desired_length_in_seconds = 0.1;
    };
    stdout = {
      output_rate = 44100;
      output_format = "S16_LE";
      output_channels = 2;
    };
    sessioncontrol = {
      allow_session_interruption = "no";
    };
    metadata = {
      enabled = "yes";
      include_cover_art = "yes";
      pipe_name = "/x/metadata.pipe";
    };
    """
    #expect(ShairportConfigRenderer.render(base) == expected + "\n")
}

@Test func aoBackendHasNoStdoutStanza() {
    var options = base
    options.backend = .ao
    let c = ShairportConfigRenderer.render(options)
    #expect(c.contains("output_backend = \"ao\";"))
    #expect(!c.contains("stdout ="))
    #expect(!c.contains("desired_length"))
    #expect(!c.contains("stdout"))
}

@Test func escaping() {
    #expect(ShairportConfigRenderer.escape("a\"b\\c", expandsEnvironment: true) == "a\\\"b\\\\c")
    #expect(ShairportConfigRenderer.escape("${HOME}", expandsEnvironment: true) == "$${HOME}")
    #expect(ShairportConfigRenderer.escape("${UNSET}", expandsEnvironment: true) == "$${UNSET}")
    #expect(ShairportConfigRenderer.escape("Loa của cubi", expandsEnvironment: true) == "Loa của cubi")
    #expect(ShairportConfigRenderer.escape("${HOME}", expandsEnvironment: false) == "${HOME}")
    // Backslashes are doubled before the environment escape is applied.
    #expect(ShairportConfigRenderer.escape("\\${HOME}", expandsEnvironment: true) == "\\\\$${HOME}")

    var options = base
    options.password = "a\"b\\c${HOME}"
    #expect(ShairportConfigRenderer.render(options).contains("password = \"a\\\"b\\\\c$${HOME}\";"))
}

@Test func passwordLine() {
    var options = base
    options.password = "p"
    let withPassword = ShairportConfigRenderer.render(options)
    #expect(withPassword.contains("password = \"p\";"))
    #expect(!ShairportConfigRenderer.render(base).contains("password"))
}

@Test func volumeClampedOneDecimal() {
    func rendered(_ volume: Double) -> String {
        var options = base
        options.startingVolumeDB = volume
        return ShairportConfigRenderer.render(options)
    }
    #expect(rendered(-40).contains("default_airplay_volume = -30.0;"))
    #expect(rendered(5).contains("default_airplay_volume = 0.0;"))
    #expect(rendered(-12.345).contains("default_airplay_volume = -12.3;"))
}
