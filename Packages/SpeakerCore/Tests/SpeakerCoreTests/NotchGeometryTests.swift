import CoreGraphics
import Foundation
import Testing
@testable import SpeakerCore

@Test func notchOnOwnersMac() {
    let n = NotchGeometry.notchRect(screen: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                                    leftAuxWidth: 790, rightAuxWidth: 790, topInset: 38)
    #expect(n == CGRect(x: 790, y: 1131, width: 220, height: 38))
}

@Test func notchOnOffsetScreen() {
    // screen (1800, -200, 1512, 982), aux 646/646, inset 32: x 2446, width 220, maxY 782
    let n = NotchGeometry.notchRect(screen: CGRect(x: 1800, y: -200, width: 1512, height: 982),
                                    leftAuxWidth: 646, rightAuxWidth: 646, topInset: 32)
    #expect(n.minX == 2446)
    #expect(n.width == 220)
    #expect(n.maxY == 782)
    #expect(n == CGRect(x: 2446, y: 750, width: 220, height: 32))
}

@Test func compactAndExpanded() {
    // compact of the owner's notch, side 36: width 292, midX 900; expanded 380×140: minX 710, maxY 1169
    let notch = CGRect(x: 790, y: 1131, width: 220, height: 38)

    let compact = NotchGeometry.compactFrame(notch: notch, sideWidth: 36)
    #expect(compact.width == 292)
    #expect(compact.midX == 900)
    #expect(compact.minY == notch.minY)
    #expect(compact.height == notch.height)

    let expanded = NotchGeometry.expandedFrame(notch: notch, size: CGSize(width: 380, height: 140))
    #expect(expanded.minX == 710)
    #expect(expanded.maxY == 1169)
    #expect(expanded.width == 380)
    #expect(expanded.height == 140)
}

@Test func islandBelowMenuBar() {
    // visibleFrame (0, 0, 1920, 1050), size 300×44: midX 960, maxY 1042
    let island = NotchGeometry.islandFrame(visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050),
                                           size: CGSize(width: 300, height: 44))
    #expect(island.midX == 960)
    #expect(island.maxY == 1042)
    #expect(island == CGRect(x: 810, y: 998, width: 300, height: 44))
}

@Test func lockScreenPlacement() {
    // screen (1800, -200, 1920, 1080), size 360×420: midX 2760, abs(minY - (-5.6)) < 1e-6
    // (floating point gives -5.599999999999994, so never compare exactly)
    let frame = NotchGeometry.lockScreenFrame(screen: CGRect(x: 1800, y: -200, width: 1920, height: 1080),
                                              size: CGSize(width: 360, height: 420))
    #expect(frame.midX == 2760)
    #expect(frame.width == 360)
    #expect(frame.height == 420)
    #expect(abs(frame.minY - (-5.6)) < 1e-6)
}
