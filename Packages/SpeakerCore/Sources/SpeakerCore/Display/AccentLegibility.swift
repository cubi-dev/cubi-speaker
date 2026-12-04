import Foundation

extension ArtworkPalette {
    public enum Appearance: Sendable, Equatable {
        case light
        case dark
    }

    /// WCAG 2 minimum for controls and graphical objects, which the progress bar and volume bars are.
    public static let minimumContrast = 3.0

    /// Flat stand-ins for the popover's system material in each appearance. The notch is black,
    /// darker than `darkBackground`, so an accent made legible for `.dark` holds there too.
    public static let lightBackground = RGB(r: 0.96, g: 0.96, b: 0.96)
    public static let darkBackground = RGB(r: 0.22, g: 0.22, b: 0.22)

    /// WCAG 2 contrast ratio, 1...21, in either argument order.
    public static func contrast(_ first: RGB, _ second: RGB) -> Double {
        let one = luminance(first)
        let two = luminance(second)
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }

    /// The accent as it should be drawn on `appearance`. A color that already reaches
    /// `minimumContrast` comes back unchanged. Otherwise its OKLab lightness moves away from the
    /// background just far enough, the hue stays, and chroma drops only as far as sRGB requires.
    public static func legible(_ color: RGB, on appearance: Appearance) -> RGB {
        let background = appearance == .dark ? darkBackground : lightBackground
        guard contrast(color, background) < minimumContrast else { return color }

        let lab = OKLab(color)
        let chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        let hue = atan2(lab.b, lab.a)

        // White on the dark background and black on the light one always pass, so the search
        // has a passing end to converge on.
        var passing = appearance == .dark ? 1.0 : 0.0
        var failing = lab.l
        for _ in 0..<32 {
            let middle = (passing + failing) / 2
            if contrast(fitted(lightness: middle, chroma: chroma, hue: hue), background) >= minimumContrast {
                passing = middle
            } else {
                failing = middle
            }
        }
        return fitted(lightness: passing, chroma: chroma, hue: hue)
    }

    /// The color at this lightness and hue with the most chroma, up to `chroma`, inside sRGB.
    private static func fitted(lightness: Double, chroma: Double, hue: Double) -> RGB {
        func color(_ amount: Double) -> RGB {
            OKLab(l: lightness, a: amount * cos(hue), b: amount * sin(hue)).rgb
        }
        let full = color(chroma)
        if isInGamut(full) { return clamped(full) }

        var inside = 0.0
        var outside = chroma
        for _ in 0..<24 {
            let middle = (inside + outside) / 2
            if isInGamut(color(middle)) { inside = middle } else { outside = middle }
        }
        return clamped(color(inside))
    }

    private static func luminance(_ color: RGB) -> Double {
        0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    private static func isInGamut(_ color: RGB) -> Bool {
        let tolerance = 1e-9
        return [color.r, color.g, color.b].allSatisfy { $0 >= -tolerance && $0 <= 1 + tolerance }
    }

    private static func clamped(_ color: RGB) -> RGB {
        RGB(r: min(max(color.r, 0), 1), g: min(max(color.g, 0), 1), b: min(max(color.b, 0), 1))
    }
}

/// sRGB transfer function, encoded to linear light. Odd-symmetric so out-of-gamut values survive.
private func linear(_ value: Double) -> Double {
    let magnitude = abs(value)
    let result = magnitude <= 0.04045 ? magnitude / 12.92 : pow((magnitude + 0.055) / 1.055, 2.4)
    return value < 0 ? -result : result
}

private func encoded(_ value: Double) -> Double {
    let magnitude = abs(value)
    let result = magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1 / 2.4) - 0.055
    return value < 0 ? -result : result
}

/// OKLab (Björn Ottosson, 2020). Its lightness and hue track perception, so moving lightness
/// keeps the color recognisably the same, which HSB brightness does not.
struct OKLab: Equatable {
    var l: Double
    var a: Double
    var b: Double

    init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    init(_ color: RGB) {
        let red = linear(color.r)
        let green = linear(color.g)
        let blue = linear(color.b)
        let lCone = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let mCone = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let sCone = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        l = 0.2104542553 * lCone + 0.7936177850 * mCone - 0.0040720468 * sCone
        a = 1.9779984951 * lCone - 2.4285922050 * mCone + 0.4505937099 * sCone
        b = 0.0259040371 * lCone + 0.7827717662 * mCone - 0.8086757660 * sCone
    }

    /// sRGB, with channels outside 0...1 when the color is outside the sRGB gamut.
    var rgb: RGB {
        let lCone = l + 0.3963377774 * a + 0.2158037573 * b
        let mCone = l - 0.1055613458 * a - 0.0638541728 * b
        let sCone = l - 0.0894841775 * a - 1.2914855480 * b
        let lLinear = lCone * lCone * lCone
        let mLinear = mCone * mCone * mCone
        let sLinear = sCone * sCone * sCone
        return RGB(r: encoded(4.0767416621 * lLinear - 3.3077115913 * mLinear + 0.2309699292 * sLinear),
                   g: encoded(-1.2684380046 * lLinear + 2.6097574011 * mLinear - 0.3413193965 * sLinear),
                   b: encoded(-0.0041960863 * lLinear - 0.7034186147 * mLinear + 1.7076147010 * sLinear))
    }
}
