import AppKit

/// The borderless, non-activating panel that carries the notch surface.
///
/// It never becomes key or main, so showing it does not pull focus from the AirPlay sender or
/// from the app the owner is using. The controller sizes it to the surface currently drawn plus
/// a 12 pt clear margin for the spring's overshoot. The window is not opaque, so clicks on the
/// clear margin pass through to the menu bar below.
@MainActor final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        // The surface is always black, so resolve the artwork accent's dark variant even in
        // light mode; the light variant is darkened for light backgrounds and would vanish.
        appearance = NSAppearance(named: .darkAqua)
    }
}
