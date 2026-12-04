import CoreGraphics
import Foundation
import ImageIO

/// A color with straight (not premultiplied) channels in 0...1.
public struct RGB: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }
}

/// Picks the one color the notch UI tints its bars with.
public enum ArtworkPalette {
    private static let sampleSide = 16
    private static let minimumAlpha = 0.05

    /// The average of the image's pixels whose HSB saturation is at least 0.2, weighted by
    /// saturation. Pixels under 5% alpha are skipped. Returns nil for greys, black, white, and anything ImageIO can't decode, so
    /// the caller falls back to the system accent.
    public static func accent(fromImageData data: Data) -> RGB? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil,
                                      width: sampleSide,
                                      height: sampleSide,
                                      bitsPerComponent: 8,
                                      bytesPerRow: sampleSide * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        var weight = 0.0
        for offset in stride(from: 0, to: sampleSide * sampleSide * 4, by: 4) {
            // Nearly invisible pixels would count as much as opaque ones, and dividing their
            // rounded channels by a tiny alpha can push a channel past 1.
            let alpha = Double(pixels[offset + 3]) / 255
            guard alpha >= minimumAlpha else { continue }
            let r = min(Double(pixels[offset]) / 255 / alpha, 1)
            let g = min(Double(pixels[offset + 1]) / 255 / alpha, 1)
            let b = min(Double(pixels[offset + 2]) / 255 / alpha, 1)
            let saturation = saturation(r: r, g: g, b: b)
            guard saturation >= 0.2 else { continue }
            sumR += r * saturation
            sumG += g * saturation
            sumB += b * saturation
            weight += saturation
        }
        guard weight > 0 else { return nil }

        let averaged = RGB(r: sumR / weight, g: sumG / weight, b: sumB / weight)
        guard saturation(r: averaged.r, g: averaged.g, b: averaged.b) >= 0.15 else { return nil }
        return averaged
    }

    private static func saturation(r: Double, g: Double, b: Double) -> Double {
        let brightest = max(r, g, b)
        let dimmest = min(r, g, b)
        guard brightest > 0 else { return 0 }
        return (brightest - dimmest) / brightest
    }
}
