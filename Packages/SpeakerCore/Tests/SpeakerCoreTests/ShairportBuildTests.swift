import Testing
@testable import SpeakerCore

@Test func parsesHomebrewBuild() {
    let b = ShairportBuild(versionString: "5.6.3-FFmpeg-libdaemon-OpenSSL-dns_sd-ao-PulseAudio-stdout-pipe-soxr-metadata-sysconfdir:/opt/homebrew/etc/shairport-sync")!
    #expect(b.version == SemVer("5.6.3"))
    #expect(b.features.isSuperset(of: ["ao", "stdout", "metadata"]))
    #expect(b.meetsMinimum)
    // The sysconfdir value is a path that contains dashes; only its name is kept.
    #expect(b.features.contains("sysconfdir"))
    #expect(!b.features.contains("sync"))
    #expect(!b.features.contains("shairport"))
}

@Test func versionsCompareAsNumbers() {
    #expect(SemVer("5.10.0")! > SemVer("5.6.3")!)
    #expect(SemVer("5.6.3")! > SemVer("5.5.2")!)
    #expect(SemVer("5.5.2")! == SemVer("5.5.2")!)
    #expect(SemVer("5.5.1")! < SemVer("5.5.2")!)

    #expect(!ShairportBuild(versionString: "5.5.1")!.meetsMinimum)
    #expect(ShairportBuild(versionString: "5.5.2")!.meetsMinimum)
    #expect(ShairportBuild(versionString: "5.6.3")!.meetsMinimum)
    #expect(ShairportBuild(versionString: "5.10.0")!.meetsMinimum)
    #expect(!ShairportBuild(versionString: "4.9.9")!.meetsMinimum)

    #expect(SemVer("garbage") == nil)
    #expect(SemVer("5.6") == nil)
    #expect(SemVer("5.6.3.1") == nil)
    #expect(SemVer("5.6.-3") == nil)
    #expect(SemVer("5.6.x") == nil)
    #expect(SemVer("") == nil)

    #expect(ShairportBuild(versionString: "garbage-FFmpeg") == nil)
    #expect(ShairportBuild(versionString: "") == nil)
    #expect(ShairportBuild(versionString: "5.6.3")?.features == [])
}

@Test func toleratesProcessOutputWhitespace() {
    // `shairport-sync -V` ends its output with a newline.
    #expect(ShairportBuild(versionString: "5.6.3\n")?.version == SemVer("5.6.3"))
    #expect(ShairportBuild(versionString: "  5.6.3-ao-stdout\n")?.features == ["ao", "stdout"])
}
