import AppKit

// Lion menu bar glyphs on an 18 × 18 pt canvas, y down. Writes lion-{ready,playing,off}.pdf and
// preview.png into the folder given as the only argument:
//   swift scripts/design/menubar-lion.swift <out-dir>
// Copy the PDFs into App/Resources/Assets.xcassets/MenuBarLion{Ready,Playing,Off}.imageset.
//
// What makes it read as a lion and not a mouse or a bear at 16 pt: a mane of pointed tufts, a tall
// face with a wide brow and a narrow jaw, small ears that sit inside the mane, and a large
// downward nose with a mouth under it.

let side: CGFloat = 18

struct Params {
    var maneCenter = CGPoint(x: 9, y: 8.9)
    var maneBase: CGFloat = 7.6
    var tuftAmp: CGFloat = 1.6
    var tufts: CGFloat = 4          // tufts per side, top to chin
    var tuftPhase: CGFloat = 0.5    // 0.5 keeps the cut away from the top and the chin
    var tuftPow: CGFloat = 2
    /// Wide brow, narrow jaw. Rounded by `faceRound`.
    var face: [CGPoint] = [CGPoint(x: 5.7, y: 6.2), CGPoint(x: 12.3, y: 6.2), CGPoint(x: 11.9, y: 10.9),
                           CGPoint(x: 10.1, y: 13.3), CGPoint(x: 7.9, y: 13.3), CGPoint(x: 6.1, y: 10.9)]
    var faceRound: CGFloat = 1.2
    var ears = true
    var earR: CGFloat = 1.0
    var earAt = CGPoint(x: 5.6, y: 5.5)   // left ear; the right one mirrors it
    var eyeY: CGFloat = 9.0
    var eyeDX: CGFloat = 2.0
    var eyeW: CGFloat = 1.15
    var eyeH: CGFloat = 1.5
    var noseTop: CGFloat = 10.6
    var noseW: CGFloat = 2.7
    var noseH: CGFloat = 1.6
    var mouth = true
    var gap: CGFloat = 0.8           // playing: gap between mane and solid face
}

/// Swept tufts: each one rises slowly and drops at its tip, mirrored left and right.
func manePath(_ p: Params) -> CGPath {
    let path = CGMutablePath()
    let n = 1440
    for i in 0..<n {
        let t = CGFloat(i) / CGFloat(n) * 2 * .pi       // 0 = top, clockwise
        let s = t <= .pi ? t : 2 * .pi - t                // mirror: distance from top
        var u = (s / .pi * p.tufts + p.tuftPhase).truncatingRemainder(dividingBy: 1)
        if u < 0 { u += 1 }
        let r = p.maneBase + p.tuftAmp * (pow(u, p.tuftPow) - 0.4)
        let pt = CGPoint(x: p.maneCenter.x + r * sin(t), y: p.maneCenter.y - r * cos(t))
        i == 0 ? path.move(to: pt) : path.addLine(to: pt)
    }
    path.closeSubpath()
    return path
}

func rounded(_ pts: [CGPoint], _ r: CGFloat) -> CGPath {
    let poly = CGMutablePath(); poly.addLines(between: pts); poly.closeSubpath()
    return poly.union(poly.copy(strokingWithWidth: 2 * r, lineCap: .round, lineJoin: .round, miterLimit: 1))
}
func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
}
func oval(_ c: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), transform: nil)
}

func facePath(_ p: Params, grow: CGFloat = 0) -> CGPath {
    var f = rounded(p.face, p.faceRound + grow)
    if p.ears {
        f = f.union(circle(p.earAt, p.earR + grow))
             .union(circle(CGPoint(x: 18 - p.earAt.x, y: p.earAt.y), p.earR + grow))
    }
    return f
}

func featuresPath(_ p: Params) -> CGPath {
    var f = oval(CGPoint(x: 9 - p.eyeDX, y: p.eyeY), p.eyeW, p.eyeH)
        .union(oval(CGPoint(x: 9 + p.eyeDX, y: p.eyeY), p.eyeW, p.eyeH))
    let hw = p.noseW / 2
    let nose = rounded([CGPoint(x: 9 - hw + 0.35, y: p.noseTop + 0.3), CGPoint(x: 9 + hw - 0.35, y: p.noseTop + 0.3),
                        CGPoint(x: 9, y: p.noseTop + p.noseH - 0.3)], 0.3)
    f = f.union(nose)
    if p.mouth {
        let m = CGMutablePath()
        let y0 = p.noseTop + p.noseH - 0.2
        m.move(to: CGPoint(x: 9, y: y0)); m.addLine(to: CGPoint(x: 9, y: y0 + 0.7))
        m.addQuadCurve(to: CGPoint(x: 7.5, y: y0 + 0.9), control: CGPoint(x: 8.3, y: y0 + 1.5))
        m.move(to: CGPoint(x: 9, y: y0 + 0.7))
        m.addQuadCurve(to: CGPoint(x: 10.5, y: y0 + 0.9), control: CGPoint(x: 9.7, y: y0 + 1.5))
        f = f.union(m.copy(strokingWithWidth: 0.6, lineCap: .round, lineJoin: .round, miterLimit: 1))
    }
    return f
}

enum Variant: String, CaseIterable { case ready, playing, off }
let slashA = CGPoint(x: 2.0, y: 1.6), slashB = CGPoint(x: 16.2, y: 15.8)

func glyphPath(_ v: Variant, _ p: Params) -> CGPath {
    var shape: CGPath
    switch v {
    case .ready, .off: shape = manePath(p).subtracting(facePath(p)).union(featuresPath(p))
    case .playing: shape = manePath(p).subtracting(facePath(p, grow: p.gap)).union(facePath(p).subtracting(featuresPath(p)))
    }
    if v == .off {
        let line = CGMutablePath(); line.move(to: slashA); line.addLine(to: slashB)
        shape = shape.subtracting(line.copy(strokingWithWidth: 3.55, lineCap: .round, lineJoin: .round, miterLimit: 1))
            .union(line.copy(strokingWithWidth: 1.35, lineCap: .round, lineJoin: .round, miterLimit: 1))
    }
    return shape
}

func draw(_ v: Variant, _ p: Params, in ctx: CGContext) {
    ctx.addPath(glyphPath(v, p))
    ctx.fillPath()
}

// MARK: - Output

let out = CommandLine.arguments[1]
let p = Params()

// Vector PDFs, black on clear, for the asset catalog.
for v in Variant.allCases {
    let url = URL(fileURLWithPath: "\(out)/lion-\(v.rawValue).pdf") as CFURL
    var box = CGRect(x: 0, y: 0, width: side, height: side)
    let pdf = CGContext(url, mediaBox: &box, nil)!
    pdf.beginPDFPage(nil)
    pdf.translateBy(x: 0, y: side); pdf.scaleBy(x: 1, y: -1)
    pdf.setFillColor(.black)
    draw(v, p, in: pdf)
    pdf.endPDFPage(); pdf.closePDF()
}

// Preview: a big view, then a light and a dark menu bar at 2x with system symbols beside it.
let scale: CGFloat = 2
let W: CGFloat = 760, H: CGFloat = 330
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
let g = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = g
let ctx = g.cgContext
ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)   // y down for the whole sheet
NSColor.white.setFill(); CGRect(x: 0, y: 0, width: W, height: H).fill()

func glyph(_ v: Variant, at o: CGPoint, size: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.translateBy(x: o.x, y: o.y); ctx.scaleBy(x: size / side, y: size / side)
    ctx.setFillColor(color)
    draw(v, p, in: ctx)
    ctx.restoreGState()
}

func symbol(_ name: String, at o: CGPoint, size: CGFloat, color: NSColor) {
    let cfg = NSImage.SymbolConfiguration(pointSize: size * 0.8, weight: .regular)
        .applying(.init(paletteColors: [color]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
    ctx.saveGState()
    ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)   // back to y up for AppKit drawing
    let s = img.size
    img.draw(in: CGRect(x: o.x, y: H - o.y - size + (size - s.height) / 2, width: s.width, height: s.height))
    ctx.restoreGState()
}

// Big view.
for (i, v) in Variant.allCases.enumerated() {
    glyph(v, at: CGPoint(x: 30 + CGFloat(i) * 150, y: 20), size: 120, color: NSColor.black.cgColor)
}
symbol("exclamationmark.triangle", at: CGPoint(x: 480, y: 20), size: 120, color: .black)

// Menu bars.
for (row, dark) in [false, true].enumerated() {
    let y = 170 + CGFloat(row) * 75
    let bg = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.92, alpha: 1)
    let fg = dark ? NSColor.white : NSColor.black
    bg.setFill(); CGRect(x: 0, y: y, width: W, height: 60).fill()
    var x: CGFloat = 30
    for size in [16, 18] as [CGFloat] {
        for v in Variant.allCases {
            glyph(v, at: CGPoint(x: x, y: y + (60 - size) / 2), size: size, color: fg.cgColor)
            x += size + 18
        }
        symbol("exclamationmark.triangle", at: CGPoint(x: x, y: y + (60 - size) / 2), size: size, color: fg)
        x += size + 40
    }
    for name in ["hifispeaker", "hifispeaker.fill", "speaker.slash", "wifi", "battery.75percent", "magnifyingglass"] {
        symbol(name, at: CGPoint(x: x, y: y + 21), size: 18, color: fg)
        x += 38
    }
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/preview.png"))
print("ok")
