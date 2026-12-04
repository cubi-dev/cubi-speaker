import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SpeakerCore

private func makeImage(red: CGFloat, green: CGFloat, blue: CGFloat,
                       alphaInfo: CGImageAlphaInfo = .premultipliedLast) -> CGImage {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                            space: colorSpace, bitmapInfo: alphaInfo.rawValue)!
    context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    return context.makeImage()!
}

private func encoded(_ image: CGImage, as type: UTType) -> Data {
    let data = CFDataCreateMutable(nil, 0)!
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    let properties: CFDictionary? = type == .jpeg
        ? ["kCGImageDestinationLossyCompressionQuality" as CFString: 1.0] as CFDictionary
        : nil
    CGImageDestinationAddImage(destination, image, properties)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func png(red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
    encoded(makeImage(red: red, green: green, blue: blue), as: .png)
}

private func jpeg(red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
    encoded(makeImage(red: red, green: green, blue: blue, alphaInfo: .noneSkipLast), as: .jpeg)
}

@Test func solidRedIsRed() throws {
    // 8×8 PNG of (1,0,0) drawn with CGContext and encoded with ImageIO: r > 0.8, g < 0.2, b < 0.2
    let accent = try #require(ArtworkPalette.accent(fromImageData: png(red: 1, green: 0, blue: 0)))
    #expect(accent.r > 0.8)
    #expect(accent.g < 0.2)
    #expect(accent.b < 0.2)
}

@Test func greyBlackWhiteHaveNoAccent() {
    // 8×8 of 0.5 grey, black, white: nil each
    #expect(ArtworkPalette.accent(fromImageData: png(red: 0.5, green: 0.5, blue: 0.5)) == nil)
    #expect(ArtworkPalette.accent(fromImageData: png(red: 0, green: 0, blue: 0)) == nil)
    #expect(ArtworkPalette.accent(fromImageData: png(red: 1, green: 1, blue: 1)) == nil)
}

@Test func garbageHasNoAccent() {
    // Data("hello".utf8): nil
    #expect(ArtworkPalette.accent(fromImageData: Data("hello".utf8)) == nil)
}

@Test func paddedJPEGHasSameAccent() throws {
    // A JPEG of solid (1,0,0) encoded with ImageIO, then 7 bytes 0xFF and zeros up to 98_304
    // bytes (the PICT layout in the spike captures): same RGB as the unpadded JPEG.
    let unpadded = jpeg(red: 1, green: 0, blue: 0)
    let unpaddedAccent = try #require(ArtworkPalette.accent(fromImageData: unpadded))

    var padded = unpadded
    padded.append(contentsOf: [UInt8](repeating: 0xFF, count: 7))
    try #require(padded.count < 98_304)
    padded.append(contentsOf: [UInt8](repeating: 0, count: 98_304 - padded.count))

    #expect(padded.count == 98_304)
    let paddedAccent = try #require(ArtworkPalette.accent(fromImageData: padded))
    #expect(paddedAccent == unpaddedAccent)
}

@Test func nearlyTransparentPixelsHaveNoAccent() {
    // 16×16 PNG of red at alpha 0.01: premultiplied, the channels are 3 of 255 and dividing by
    // alpha rounds them up to full red. Invisible pixels must not pick the accent: nil.
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.01))
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let data = encoded(context.makeImage()!, as: .png)
    #expect(ArtworkPalette.accent(fromImageData: data) == nil)
}
