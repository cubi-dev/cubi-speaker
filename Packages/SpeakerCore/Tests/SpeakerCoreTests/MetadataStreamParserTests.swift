import Foundation
import Testing
@testable import SpeakerCore

private let pvolItem = "<item><type>73736e63</type><code>70766f6c</code><length>23</length>\n<data encoding=\"base64\">\nLTMuMTIsLTUuMDIsLTk2LjMwLDAuMDA=</data></item>\n"
private let pendItem = "<item><type>73736e63</type><code>70656e64</code><length>0</length></item>\n"

private let pvol = MetadataItem(type: FourCC("ssnc"), code: FourCC("pvol"),
                                data: Data("-3.12,-5.02,-96.30,0.00".utf8))
private let pend = MetadataItem(type: FourCC("ssnc"), code: FourCC("pend"), data: nil)

@Test func parsesVolumeItem() {
    var p = MetadataStreamParser()
    #expect(p.feed(Data(pvolItem.utf8)) == [pvol])
}

@Test func itemWithoutDataHasNilData() {
    var p = MetadataStreamParser()
    #expect(p.feed(Data(pendItem.utf8)) == [pend])
}

@Test func itemSplitAtEveryByte() {
    let bytes = Data((pvolItem + pendItem).utf8)
    for i in 0...bytes.count {
        var p = MetadataStreamParser()
        let items = p.feed(bytes.prefix(i)) + p.feed(bytes.dropFirst(i))
        #expect(items == [pvol, pend], "split at byte \(i)")
    }
}

@Test func largeArtworkInSmallChunks() {
    var payload = Data([0xFF, 0xD8, 0xFF])
    payload.append(contentsOf: (3..<98_304).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let item = "<item><type>73736e63</type><code>50494354</code><length>98304</length>\n<data encoding=\"base64\">\n"
        + payload.base64EncodedString() + "</data></item>\n"
    let bytes = Data(item.utf8)

    var p = MetadataStreamParser()
    var items: [MetadataItem] = []
    var offset = 0
    while offset < bytes.count {
        let end = min(offset + 4_096, bytes.count)
        items += p.feed(bytes.subdata(in: offset..<end))
        offset = end
    }
    #expect(items.count == 1)
    #expect(items.first?.code == FourCC("PICT"))
    #expect(items.first?.data == payload)
}

@Test func crashMidItemThenGoodItem() {
    var p = MetadataStreamParser()
    #expect(p.feed(Data(("<item><type>73736e63</type><code>70" + pvolItem).utf8)) == [pvol])
}

@Test func dropsBufferPastFourMegabytes() {
    // An item that never closes within 4 MB is dropped, so its late closing tag yields nothing.
    // Without the drop, the late closing tag would complete the stuck item, and the parser would
    // return a bogus pvol item (its 4 MB + 1 "x" run is not valid base64, so its data is nil).
    var p = MetadataStreamParser()
    let open = "<item><type>73736e63</type><code>70766f6c</code><length>0</length>\n<data encoding=\"base64\">\n"
    var stuck = Data(open.utf8)
    stuck.append(Data(repeating: UInt8(ascii: "x"), count: 4 * 1024 * 1024 + 1))
    #expect(p.feed(stuck).isEmpty)
    #expect(p.feed(Data(("</data></item>\n" + pvolItem).utf8)) == [pvol])
}

@Test(.enabled(if: RealCapture.isAvailable)) func parsesRealCapture() throws {
    let file = try Data(contentsOf: RealCapture.musicURL)

    var p = MetadataStreamParser()
    var items: [MetadataItem] = []
    var offset = 0
    while offset < file.count {
        let end = min(offset + 65_536, file.count)
        items += p.feed(file.subdata(in: offset..<end))
        offset = end
    }

    var closings = 0
    var searchFrom = file.startIndex
    while let r = file.range(of: Data("</item>".utf8), in: searchFrom..<file.endIndex) {
        closings += 1
        searchFrom = r.upperBound
    }
    #expect(items.count == closings)

    let codes = Set(items.map(\.code))
    for code in ["pbeg", "mdst", "minm", "asar", "asal", "PICT", "prgr"] {
        #expect(codes.contains(FourCC(code)), "missing \(code)")
    }
    #expect(!codes.contains(FourCC("snam")))

    let art = try #require(items.first { $0.code == FourCC("PICT") && !($0.data?.isEmpty ?? true) }?.data)
    #expect(art.count == 180_224)
    #expect(Array(art.prefix(3)) == [0xFF, 0xD8, 0xFF])
}
