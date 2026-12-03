import Testing
@testable import SpeakerCore

@Test func menuBarTitleCountsCharacters() {
    // Review Focus 3
    #expect(MenuBarTitle.truncate("Short") == "Short")

    let family = "👨‍👩‍👧"
    let longFamily = String(repeating: family, count: 30)
    #expect(MenuBarTitle.truncate(longFamily) == String(repeating: family, count: 24) + "…")

    let longU = String(repeating: "Ữ", count: 25)
    #expect(MenuBarTitle.truncate(longU).count == 25)   // 24 + "…"
    #expect(MenuBarTitle.truncate(longU) == String(repeating: "Ữ", count: 24) + "…")
}
