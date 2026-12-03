import AppKit
import Observation
import os

/// How the lock spike puts its panel above the lock screen.
enum LockVariant: String, CaseIterable, Identifiable {
    case skyLight
    case shielding
    case both

    var id: Self { self }

    var title: String {
        switch self {
        case .skyLight: "SkyLight space only"
        case .shielding: "Shielding window level only"
        case .both: "SkyLight space and shielding level"
        }
    }
}

/// Shows a red test panel while the screen is locked. A new panel is made on every lock, so a
/// panel moved into the SkyLight space never carries over into the next variant.
@MainActor @Observable final class LockSpike {
    var variant: LockVariant = .both
    /// What the last lock did. Kept after unlock so the owner can read it from the menu.
    private(set) var lastLock = "No lock seen yet"

    @ObservationIgnored private var panel: LockSpikePanel?
    @ObservationIgnored private let logger = Logger(subsystem: "dev.cubi.speaker", category: "lock-spike")

    func screenLocked() {
        hide()
        guard let panel = LockSpikePanel.make() else {
            lastLock = "Last lock: no screen to show the panel on"
            logger.notice("\(self.lastLock, privacy: .public)")
            return
        }
        panel.level = variant == .skyLight
            ? .statusBar
            : NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        panel.orderFrontRegardless()

        let bridge = SkyLightBridge.shared
        var delegated = false
        if variant != .shielding, panel.windowNumber > 0, bridge.canDelegateToLockScreen {
            bridge.delegateToLockScreen(panel)
            delegated = true
        }
        self.panel = panel
        lastLock = "Last lock: \(variant.title), window \(panel.windowNumber), SkyLight \(delegated ? "used" : "not used")"
        logger.notice("\(self.lastLock, privacy: .public)")
    }

    func screenUnlocked() {
        hide()
        logger.notice("Unlocked")
    }

    private func hide() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}

final class LockSpikePanel: NSPanel {
    private static let size = NSSize(width: 360, height: 420)
    /// The card's bottom edge sits at this fraction of the screen height (spec: lock card).
    private static let bottomFraction: CGFloat = 0.18

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// A panel on the built-in screen, or on the menu bar screen when the built-in one is off.
    /// Never `NSScreen.main`: that is the screen with keyboard focus (spec: lock card).
    static func make() -> LockSpikePanel? {
        guard let screen = NSScreen.screens.first(where: \.isBuiltIn) ?? NSScreen.screens.first
        else { return nil }
        let bounds = screen.frame
        let frame = NSRect(x: bounds.midX - size.width / 2,
                           y: bounds.minY + bounds.height * bottomFraction,
                           width: size.width, height: size.height)

        // `defer: false` gives the panel a window number now, which the SkyLight call needs.
        let panel = LockSpikePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        // The default `true` would hide the panel the moment the screen locks.
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.backgroundColor = .systemRed

        let label = NSTextField(labelWithString: "lock spike")
        label.font = .systemFont(ofSize: 32, weight: .bold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        panel.contentView = content
        return panel
    }
}
