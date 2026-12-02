import Testing
@testable import SpeakerCore

@Test func hexRoundTrip() {
    #expect(FourCC(hex: "70766f6c") == FourCC("pvol"))
    #expect(FourCC(hex: "70766f6c")?.rawValue == 0x70766f6c)
    #expect(FourCC(hex: "70766F6C") == FourCC("pvol"))        // uppercase A-F hex digits
    #expect(FourCC(hex: "50494354") == FourCC("PICT"))
    #expect(FourCC(hex: "73736e63")?.description == "ssnc")
    #expect(FourCC(hex: "zz") == nil)
    #expect(FourCC(hex: "7073") == nil)
    #expect(FourCC(hex: "70766f6c0") == nil)                  // 9 hex digits
    #expect(FourCC(hex: "+0766f6c") == nil)                   // sign prefix
    #expect(FourCC(hex: " 0766f6c") == nil)                   // leading space
}
