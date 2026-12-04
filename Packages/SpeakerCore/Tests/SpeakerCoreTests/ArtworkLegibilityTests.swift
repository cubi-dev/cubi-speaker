import Foundation
import Testing
@testable import SpeakerCore

private func hue(_ color: RGB) -> Double {
    let lab = OKLab(color)
    return atan2(lab.b, lab.a)
}

private func hueDistance(_ lhs: RGB, _ rhs: RGB) -> Double {
    let raw = abs(hue(lhs) - hue(rhs))
    return min(raw, 2 * .pi - raw)
}

private func inGamut(_ color: RGB) -> Bool {
    [color.r, color.g, color.b].allSatisfy { (0...1).contains($0) }
}

@Test func contrastRatioMatchesWCAGEndpoints() {
    let white = RGB(r: 1, g: 1, b: 1)
    let black = RGB(r: 0, g: 0, b: 0)
    #expect(abs(ArtworkPalette.contrast(white, black) - 21) < 0.01)
    #expect(abs(ArtworkPalette.contrast(black, white) - 21) < 0.01)
    #expect(abs(ArtworkPalette.contrast(white, white) - 1) < 0.0001)
}

@Test func oklabRoundTripsSRGB() {
    let color = RGB(r: 0.2, g: 0.55, b: 0.8)
    let back = OKLab(color).rgb
    #expect(abs(back.r - color.r) < 1e-6)
    #expect(abs(back.g - color.g) < 1e-6)
    #expect(abs(back.b - color.b) < 1e-6)
}

/// The owner's dark-mode report: a dark, low-key accent vanished on the dark popover.
@Test func darkAccentIsLiftedOnDarkBackground() {
    let murky = RGB(r: 0.22, g: 0.17, b: 0.11)
    #expect(ArtworkPalette.contrast(murky, ArtworkPalette.darkBackground) < ArtworkPalette.minimumContrast)

    let fixed = ArtworkPalette.legible(murky, on: .dark)
    #expect(ArtworkPalette.contrast(fixed, ArtworkPalette.darkBackground) >= ArtworkPalette.minimumContrast)
    #expect(inGamut(fixed))
    #expect(hueDistance(fixed, murky) < 0.12)
}

@Test func paleAccentIsDeepenedOnLightBackground() {
    let pale = RGB(r: 0.96, g: 0.9, b: 0.62)
    #expect(ArtworkPalette.contrast(pale, ArtworkPalette.lightBackground) < ArtworkPalette.minimumContrast)

    let fixed = ArtworkPalette.legible(pale, on: .light)
    #expect(ArtworkPalette.contrast(fixed, ArtworkPalette.lightBackground) >= ArtworkPalette.minimumContrast)
    #expect(inGamut(fixed))
    #expect(hueDistance(fixed, pale) < 0.12)
}

/// A color that already stands out keeps the artwork's exact character.
@Test func legibleAccentIsUnchanged() {
    let teal = RGB(r: 0.1, g: 0.45, b: 0.5)
    #expect(ArtworkPalette.legible(teal, on: .light) == teal)

    let coral = RGB(r: 0.95, g: 0.5, b: 0.4)
    #expect(ArtworkPalette.legible(coral, on: .dark) == coral)
}

/// Saturated extremes have to give up chroma to reach the target lightness and stay in sRGB.
@Test func saturatedBlueStaysInGamutOnDark() {
    let navy = RGB(r: 0.05, g: 0.05, b: 0.55)
    let fixed = ArtworkPalette.legible(navy, on: .dark)
    #expect(ArtworkPalette.contrast(fixed, ArtworkPalette.darkBackground) >= ArtworkPalette.minimumContrast)
    #expect(inGamut(fixed))
    #expect(hueDistance(fixed, navy) < 0.12)
}
