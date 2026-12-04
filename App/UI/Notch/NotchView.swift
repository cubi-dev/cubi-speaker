import AppKit
import Observation
import SpeakerCore
import SwiftUI

/// Sizes shared by the controller's window frames and the views that fill them.
enum NotchMetrics {
    /// Fillet (10) + gutter (8) + 25 pt of bars + 5 pt clear of the hardware notch.
    static let compactSideWidth: CGFloat = 48
    /// Space between the content and the black edge, measured from the inset side wall.
    static let gutter: CGFloat = 8
    static let islandSize = CGSize(width: 300, height: 44)
    static let expandedSize = CGSize(width: 380, height: 140)
    static let compactArtwork: CGFloat = 22
    static let expandedArtwork: CGFloat = 72
    static let compactBarHeight: CGFloat = 18
    static let expandedBarHeight: CGFloat = 16
    /// The Notch-style fillet that blends the black shape into the menu bar, per mode.
    static let compactFillet: CGFloat = 10
    static let expandedFillet: CGFloat = 14
    /// Clear room around the drawn surface, on the sides and below it, so the spring's overshoot
    /// is never cut off by the window edge.
    static let overshootMargin: CGFloat = 12
}

/// What the panel currently draws. The controller keeps the window frame in step with this.
enum NotchMode: Hashable {
    case hidden
    case hoverArea
    case compact(NotchStyle)
    case expanded(NotchStyle)

    /// Larger modes rank higher; moving up uses the livelier opening spring.
    var rank: Int {
        switch self {
        case .hidden: 0
        case .hoverArea: 1
        case .compact: 2
        case .expanded: 3
        }
    }
}

/// The small piece of mutable state the controller pushes into SwiftUI.
@MainActor @Observable final class NotchPresentation {
    var mode = NotchMode.hidden
    /// The style of the last shown surface. It stays set while hidden so the surface knows where
    /// to shrink to: into the hardware notch, or down to a dot for the Island.
    var style = NotchStyle.notch
    /// True when the latest mode change makes the surface larger.
    var growing = true
    /// The notch height, so the expanded card can keep its content clear of the hardware.
    var topInset: CGFloat = 0
    /// Each mode's own size. The window is larger (overshoot margin, delayed shrink), so the
    /// surface stays pinned to the top at the size of the mode it shows.
    var compactSize = CGSize.zero
    var expandedSize = CGSize.zero
    var hoverSize = CGSize.zero
    @ObservationIgnored var onHover: ((Bool) -> Void)?
}

/// One black surface that changes size and corner shape between modes, like the iPhone's Dynamic
/// Island. The content of each mode sits on top of it, clipped to it, and fades and unblurs in as
/// the surface opens.
struct NotchView: View {
    let model: AppModel
    let presentation: NotchPresentation

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace
    /// The last picture, kept for `placeholderDelay` after the model clears it.
    @State private var heldArtwork: NSImage?

    /// A track change clears the artwork before the new picture arrives. Every tile shows the
    /// old picture for this long, so a quick clear-then-arrive turns over once, old to new,
    /// instead of flashing the placeholder in between. It lives here, not in each tile, so a
    /// tile that appears during the gap (the card opening) shows the same picture.
    private static let placeholderDelay: Duration = .milliseconds(600)

    private var displayedArtwork: NSImage? {
        model.artworkImage ?? heldArtwork
    }

    var body: some View {
        let geometry = SurfaceGeometry(presentation)
        ZStack(alignment: .top) {
            surface(geometry)
                // Reduce Motion: each mode gets its own surface and the two crossfade, so
                // nothing changes size or shape on screen.
                .id(reduceMotion ? AnyHashable(presentation.mode) : AnyHashable("surface"))
                .transition(.opacity)

            // Hover follows the size the surface is heading to, not the transparent margin.
            HoverReporter { presentation.onHover?($0) }
                .frame(width: geometry.hoverSize.width, height: geometry.hoverSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(animation, value: presentation.mode)
        .task(id: model.artworkImage.map(ObjectIdentifier.init)) {
            if let image = model.artworkImage {
                heldArtwork = image
                return
            }
            do { try await Task.sleep(for: Self.placeholderDelay) } catch { return }
            heldArtwork = nil
        }
    }

    /// Opening springs with a small overshoot so the surface feels alive; closing settles without
    /// one and a little faster, because an exit should get out of the way.
    private var animation: Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.2)
        }
        return presentation.growing
            ? .spring(response: 0.44, dampingFraction: 0.72)
            : .spring(response: 0.36, dampingFraction: 0.9)
    }

    private func surface(_ geometry: SurfaceGeometry) -> some View {
        let shape = SurfaceShape(style: presentation.style,
                                 topRadius: geometry.topRadius,
                                 bottomRadius: geometry.bottomRadius)
        return shape
            .fill(Color.black)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay(alignment: .top) { content }
            .clipShape(shape)
            .opacity(geometry.opacity)
    }

    @ViewBuilder private var content: some View {
        // Reduce Motion crossfades whole surfaces; nothing should fly across.
        let matchSpace: Namespace.ID? = reduceMotion ? nil : namespace
        switch presentation.mode {
        case .hidden, .hoverArea:
            EmptyView()
        case .compact(let style):
            CompactContent(model: model, artwork: displayedArtwork, style: style,
                           namespace: matchSpace)
                .frame(width: presentation.compactSize.width,
                       height: presentation.compactSize.height)
                .transition(.compactContent)
        case .expanded(let style):
            ExpandedContent(model: model,
                            artwork: displayedArtwork,
                            style: style,
                            topInset: presentation.topInset,
                            namespace: matchSpace)
                .frame(width: presentation.expandedSize.width,
                       height: presentation.expandedSize.height)
                .transition(.expandedContent)
        }
    }
}

/// The surface's size and corners for one mode.
private struct SurfaceGeometry {
    var size: CGSize
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var opacity: Double
    /// Where hover counts. Hidden has none.
    var hoverSize: CGSize

    @MainActor init(_ presentation: NotchPresentation) {
        let hover = presentation.hoverSize
        switch presentation.mode {
        case .hidden:
            switch presentation.style {
            case .notch:
                // Shrinks back into the hardware notch. Black on black, so it is gone before
                // the window is ordered out.
                self.init(size: hover, topRadius: 6, bottomRadius: 8, opacity: 1, hoverSize: .zero)
            case .island:
                // Draws in to a dot and fades, the way the Island closes.
                let diameter = presentation.compactSize.height
                self.init(size: CGSize(width: diameter, height: diameter),
                          topRadius: 0, bottomRadius: diameter / 2, opacity: 0, hoverSize: .zero)
            }
        case .hoverArea:
            self.init(size: hover, topRadius: 6, bottomRadius: 8, opacity: 1, hoverSize: hover)
        case .compact(.notch):
            let size = presentation.compactSize
            self.init(size: size, topRadius: NotchMetrics.compactFillet, bottomRadius: 12,
                      opacity: 1, hoverSize: size)
        case .compact(.island):
            let size = presentation.compactSize
            self.init(size: size, topRadius: 0, bottomRadius: size.height / 2,
                      opacity: 1, hoverSize: size)
        case .expanded(.notch):
            let size = presentation.expandedSize
            self.init(size: size, topRadius: NotchMetrics.expandedFillet, bottomRadius: 24,
                      opacity: 1, hoverSize: size)
        case .expanded(.island):
            let size = presentation.expandedSize
            self.init(size: size, topRadius: 0, bottomRadius: 30, opacity: 1, hoverSize: size)
        }
    }

    private init(size: CGSize, topRadius: CGFloat, bottomRadius: CGFloat, opacity: Double,
                 hoverSize: CGSize) {
        self.size = size
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        self.opacity = opacity
        self.hoverSize = hoverSize
    }
}

// MARK: - Content transitions

/// Content arriving out of a soft blur and a slightly smaller scale, or leaving into one.
private struct MaterializeModifier: ViewModifier {
    let scale: CGFloat
    let blur: CGFloat
    let opacity: Double
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .blur(radius: blur)
            .opacity(opacity)
    }

    static let identity = MaterializeModifier(scale: 1, blur: 0, opacity: 1, anchor: .center)
}

private extension AnyTransition {
    /// Compact content comes in just after the surface starts to move, and leaves at once so the
    /// surface can close over an empty black shape.
    @MainActor static var compactContent: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: MaterializeModifier(scale: 0.92, blur: 3, opacity: 0, anchor: .center),
                identity: .identity)
                .animation(.spring(response: 0.36, dampingFraction: 0.9).delay(0.06)),
            removal: .modifier(
                active: MaterializeModifier(scale: 0.96, blur: 3, opacity: 0, anchor: .center),
                identity: .identity)
                .animation(.easeOut(duration: 0.12)))
    }

    /// The card's content grows down from the top as the surface opens, a beat behind it, so the
    /// shape leads and the content follows. It leaves faster than it came.
    @MainActor static var expandedContent: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: MaterializeModifier(scale: 0.9, blur: 6, opacity: 0, anchor: .top),
                identity: .identity)
                .animation(.spring(response: 0.44, dampingFraction: 0.86).delay(0.08)),
            removal: .modifier(
                active: MaterializeModifier(scale: 0.95, blur: 5, opacity: 0, anchor: .top),
                identity: .identity)
                .animation(.easeIn(duration: 0.14)))
    }
}

/// Lets the artwork and the bars travel between their compact and expanded places. Off when
/// there is no namespace (Reduce Motion).
private struct MatchedPlacement: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

// MARK: - Compact

private struct CompactContent: View {
    let model: AppModel
    let artwork: NSImage?
    let style: NotchStyle
    let namespace: Namespace.ID?

    var body: some View {
        HStack(spacing: 0) {
            ArtworkTile(image: artwork,
                        size: NotchMetrics.compactArtwork,
                        cornerRadius: 6,
                        namespace: namespace)
                .padding(.leading, sideInset)

            Spacer(minLength: 6)

            LevelBars(model: model,
                      isLive: isLive,
                      maxHeight: NotchMetrics.compactBarHeight,
                      accent: accent)
                .modifier(MatchedPlacement(id: "bars", namespace: namespace))
                .padding(.trailing, sideInset)
        }
    }

    /// The notch shape's side walls sit one fillet in from the frame edge; the capsule's round
    /// ends already leave room.
    private var sideInset: CGFloat {
        style == .notch ? NotchMetrics.compactFillet + NotchMetrics.gutter : 12
    }

    private var isLive: Bool {
        model.nowPlaying.isActive && !model.nowPlaying.isPaused
    }

    private var accent: Color {
        model.accent ?? .accentColor
    }
}

// MARK: - Expanded

private struct ExpandedContent: View {
    let model: AppModel
    let artwork: NSImage?
    let style: NotchStyle
    let topInset: CGFloat
    let namespace: Namespace.ID?

    private var display: NowPlaying.DisplayState { model.nowPlaying.display }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// New text arrives out of a light blur while the old one blurs away, in step with the
    /// artwork turn. Reduce Motion keeps a plain crossfade.
    private var textTransition: AnyTransition {
        reduceMotion ? .opacity : AnyTransition(.blurReplace)
    }

    private var textAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.4, dampingFraction: 1)
    }

    /// The notch style hangs from the hardware notch, so its content starts below it. The Island
    /// card sits below the menu bar and has no notch to clear.
    private var notchInset: CGFloat {
        style == .notch ? topInset : 0
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .top, spacing: 12) {
                ArtworkTile(image: artwork,
                            size: NotchMetrics.expandedArtwork,
                            cornerRadius: 12,
                            namespace: namespace)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 8) {
                        // A ZStack so the old and new titles overlap while they swap,
                        // instead of sitting side by side.
                        ZStack(alignment: .topLeading) {
                            Text(verbatim: title)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .id(title)
                                .transition(textTransition)
                        }
                        .animation(textAnimation, value: title)

                        Spacer(minLength: 4)

                        LevelBars(model: model,
                                  isLive: isLive,
                                  maxHeight: NotchMetrics.expandedBarHeight,
                                  accent: accent)
                            .modifier(MatchedPlacement(id: "bars", namespace: namespace))
                    }

                    if let artist = display.artist, !artist.isEmpty {
                        ZStack(alignment: .topLeading) {
                            Text(verbatim: artist)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                                .id(artist)
                                .transition(textTransition)
                        }
                        .animation(textAnimation, value: artist)
                    }

                    if let progress = display.progress, progress.duration > 0 {
                        ProgressRow(model: model, progress: progress, accent: accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 2)

            bottomRow
        }
        // The notch card's side walls sit one fillet in; the Island card's 30 pt corners need a
        // little more room than its straight edges.
        .padding(.horizontal, style == .notch ? NotchMetrics.expandedFillet + 12 : 18)
        .padding(.top, notchInset > 0 ? notchInset + NotchMetrics.gutter : 16)
        .padding(.bottom, 10)
    }

    private var title: String {
        if let title = display.title, !title.isEmpty {
            return title
        }
        return String(localized: "Playing")
    }

    private var isLive: Bool {
        display.isActive && !display.isPaused
    }

    private var accent: Color {
        model.accent ?? .accentColor
    }

    private var bottomRow: some View {
        HStack(spacing: 8) {
            if let device = display.deviceName, !device.isEmpty {
                Text("from \(device)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            if let volume = display.volume {
                SenderVolumeView(volume: volume, accent: accent)
            }
        }
        .frame(height: 16)
    }
}

// MARK: - Pieces

/// The artwork, which turns over like a card when a new picture arrives.
///
/// The tile starts on the picture it is given, so a tile that appears (the card opening) shows
/// it from its first frame, with no placeholder and no turn. NotchView already holds the old
/// picture across a track change, so every change the tile sees is a real one.
private struct ArtworkTile: View {
    let image: NSImage?
    let size: CGFloat
    let cornerRadius: CGFloat
    let namespace: Namespace.ID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: NSImage?

    init(image: NSImage?, size: CGFloat, cornerRadius: CGFloat, namespace: Namespace.ID?) {
        self.image = image
        self.size = size
        self.cornerRadius = cornerRadius
        self.namespace = namespace
        _shown = State(initialValue: image)
    }

    var body: some View {
        ZStack {
            face(shown)
                .id(shown.map(ObjectIdentifier.init))
                .transition(reduceMotion ? .opacity : .artworkTurn)
        }
        // Flexible inside, fixed outside: the matched placement can grow the tile from its
        // compact size to its card size while it travels.
        .modifier(MatchedPlacement(id: "artwork", namespace: namespace))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onChange(of: image.map(ObjectIdentifier.init)) {
            guard image !== shown else { return }
            // The turn's two halves carry their own timing; this transaction only starts them.
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25)
                                       : .spring(response: 0.4, dampingFraction: 0.8)) {
                shown = image
            }
        }
    }

    private func face(_ image: NSImage?) -> some View {
        Color.clear
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "hifispeaker.fill")
                            .font(.system(size: size * 0.42))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// One half of the artwork turn: the picture rotated about its vertical axis, a little smaller
/// and softer while it is edge-on.
private struct ArtworkTurnModifier: ViewModifier {
    let degrees: Double
    let scale: CGFloat
    let blur: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .scaleEffect(scale)
            .blur(radius: blur)
            .opacity(opacity)
    }

    static let identity = ArtworkTurnModifier(degrees: 0, scale: 1, blur: 0, opacity: 1)
}

private extension AnyTransition {
    /// The old picture turns away quickly; the new one turns in on a spring once the old one is
    /// nearly edge-on, so the two read as one card turning over. Exit is shorter than entrance,
    /// and the rotation spring (damping 0.8, response 0.4) is the value Apple uses for rotation.
    @MainActor static var artworkTurn: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: ArtworkTurnModifier(degrees: -90, scale: 0.88, blur: 1.5, opacity: 0),
                identity: .identity)
                .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.14)),
            removal: .modifier(
                active: ArtworkTurnModifier(degrees: 90, scale: 0.88, blur: 1.5, opacity: 0),
                identity: .identity)
                .animation(.easeIn(duration: 0.16)))
    }
}

private struct ProgressRow: View {
    let model: AppModel
    let progress: PlaybackProgress
    let accent: Color

    var body: some View {
        if isLive {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(elapsed: model.nowPlaying.elapsed(at: context.date) ?? 0)
            }
        } else {
            content(elapsed: model.nowPlaying.elapsed(at: Date()) ?? 0)
        }
    }

    private var isLive: Bool {
        model.nowPlaying.isActive && !model.nowPlaying.isPaused
    }

    private func content(elapsed: TimeInterval) -> some View {
        VStack(spacing: 3) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(accent)
                        .frame(width: geometry.size.width * fraction(elapsed))
                }
            }
            .frame(height: 4)

            HStack(spacing: 0) {
                Text(Self.time(elapsed))
                Spacer(minLength: 8)
                Text(Self.time(progress.duration))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.55))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(String(localized: "\(Self.time(elapsed)) of \(Self.time(progress.duration))")))
    }

    private func fraction(_ elapsed: TimeInterval) -> CGFloat {
        guard progress.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, elapsed / progress.duration)))
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total >= 3_600 {
            return String(format: "%d:%02d:%02d", total / 3_600, (total % 3_600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Five read-only bars for the sender's AirPlay volume, on the always-black card.
private struct SenderVolumeView: View {
    let volume: SenderVolume
    let accent: Color

    private let barCount = 5

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: volume.isMuted ? "speaker.slash.fill" : "speaker.fill")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 14, alignment: .leading)

            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(isOn(index) ? accent : Color.white.opacity(0.22))
                        .frame(width: 3, height: height(index))
                }
            }
        }
        .frame(height: 16, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Volume"))
        .accessibilityValue(Text(verbatim: "\(Int(volume.fraction * 100))%"))
    }

    private func isOn(_ index: Int) -> Bool {
        let filled = Int((volume.fraction * Double(barCount)).rounded(.up))
        return index < filled
    }

    private func height(_ index: Int) -> CGFloat {
        5 + CGFloat(index) * 2.5
    }
}

// MARK: - Shape

/// The black surface. Its two radii animate, so the corners reshape in the same spring that
/// resizes it.
///
/// - Notch style: hugs the top edge, with concave top fillets that blend it into the menu bar
///   around the hardware notch, and rounded bottom corners.
/// - Island style: a continuous rounded rectangle; a corner radius of half the height makes it a
///   capsule, and a square frame makes it a dot.
private struct SurfaceShape: Shape {
    var style: NotchStyle
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        switch style {
        case .notch:
            return notchPath(in: rect)
        case .island:
            let radius = max(0, min(bottomRadius, rect.width / 2, rect.height / 2))
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        }
    }

    private func notchPath(in rect: CGRect) -> Path {
        let top = max(0, min(topRadius, rect.width / 4, rect.height / 2))
        let bottom = max(0, min(bottomRadius, rect.width / 4, rect.height - top))

        var path = Path()
        // The closing line is the full-width top edge. The controls pull each fillet inward so
        // it leaves that edge horizontally and meets the inset side wall vertically: a concave
        // fillet that blends the black shape into the screen top around the hardware notch.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
                          control: CGPoint(x: rect.minX + top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
                          control: CGPoint(x: rect.maxX - top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Hover

/// Tracks hover while the app is inactive, with an `.activeAlways` area. NotchView sizes it to
/// the surface's target size, so the transparent overshoot margin never counts as hover; the
/// Notch-style hover area draws the surface as an opaque black shape over the hardware notch.
private struct HoverReporter: NSViewRepresentable {
    let onHover: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> HoverTrackingView {
        let view = HoverTrackingView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: HoverTrackingView, context: Context) {
        nsView.onHover = onHover
    }
}

@MainActor private final class HoverTrackingView: NSView {
    var onHover: (@MainActor (Bool) -> Void)?
    private var currentArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let currentArea {
            removeTrackingArea(currentArea)
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        currentArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(false)
    }
}
