import AppKit
import os
import SpeakerCore
import SwiftUI

/// Owns the lock screen card: creates the panel once, keeps its frame on the current screen, and
/// shows it only while the screen is locked, a session is active, the setting is on, and SkyLight
/// can lift the panel above the lock screen.
@MainActor final class LockScreenPanelController {
    private let model: AppModel
    private let panel: LockScreenPanel
    private let logger = Logger(subsystem: "dev.cubi.speaker", category: "lock-screen")

    private var isLocked = false
    private var isVisible = false
    private var screenToken: NSObjectProtocol?

    /// The card, in screen coordinates. The window adds the shadow margin around it.
    private static let cardSize = CGSize(width: 360, height: 420)
    private static let shadowMargin: CGFloat = 24

    init(model: AppModel) {
        self.model = model
        self.panel = LockScreenPanel()
        observeScreenChanges()
    }

    /// Shows the card when all four hold: the screen is locked, the setting is on, a session is
    /// active (paused still counts), and SkyLight can delegate the panel. Hides it otherwise.
    func update(isLocked: Bool, model: AppModel) {
        self.isLocked = isLocked
        let display = model.nowPlaying.display
        let shouldShow = isLocked
            && model.settings.showOnLockScreen
            && display.isActive
            && SkyLightBridge.shared.canDelegateToLockScreen
        if shouldShow {
            show()
        } else {
            hide(reason: hideReason(isLocked: isLocked, model: model))
        }
    }

    // MARK: - Show and hide

    private func show() {
        guard let screen = targetScreen else {
            hide(reason: "no screen")
            return
        }
        let frame = Self.windowFrame(for: screen)
        if isVisible {
            // Already showing: nothing to do unless the screen changed under it.
            if panel.frame != frame {
                panel.setFrame(frame, display: true)
            }
            return
        }

        panel.setFrame(frame, display: false)
        // The card view lives only while shown, so unlocked playback runs no hidden progress
        // timer and no off-screen blur.
        panel.contentView = Self.makeContent(model: model)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // Every show, not only the first: ordering the window out and back in may put it back
        // on the current space. The bridge creates the level-400 space once and reuses it.
        SkyLightBridge.shared.delegateToLockScreen(panel)
        isVisible = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = 1
        }
        logger.notice("showing lock screen card (locked)")
    }

    /// Hides at once, with no fade: the level-400 space also sits above the desktop, so a
    /// fade-out at unlock would draw the card over the desktop.
    private func hide(reason: String) {
        guard isVisible else { return }
        isVisible = false
        panel.orderOut(nil)
        panel.alphaValue = 0
        panel.contentView = nil
        logger.notice("hid lock screen card (\(reason, privacy: .public))")
    }

    private func hideReason(isLocked: Bool, model: AppModel) -> String {
        if !isLocked { return "unlocked" }
        if !model.settings.showOnLockScreen { return "setting off" }
        if !model.nowPlaying.display.isActive { return "session ended" }
        return "SkyLight unavailable"
    }

    private static func makeContent(model: AppModel) -> NSView {
        let hosting = NSHostingView(rootView: LockScreenView(model: model))
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        return hosting
    }

    // MARK: - Screen

    private var targetScreen: NSScreen? {
        NSScreen.screens.first(where: \.isBuiltIn) ?? NSScreen.screens.first
    }

    private static func windowFrame(for screen: NSScreen) -> NSRect {
        NotchGeometry.lockScreenFrame(screen: screen.frame, size: cardSize)
            .insetBy(dx: -shadowMargin, dy: -shadowMargin)
    }

    private func observeScreenChanges() {
        screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenParametersChanged() }
            }
    }

    private func screenParametersChanged() {
        // Re-frame a visible card for clamshell and resolution changes; update hides it if the
        // session, setting, or screen went away in the meantime.
        update(isLocked: isLocked, model: model)
    }
}

/// The borderless, non-activating panel that carries the lock screen card. It never becomes key
/// or main and ignores every mouse event, so the password field and Touch ID keep working. Its
/// level stays `.statusBar`; the controller moves it into the SkyLight space above the lock
/// screen.
@MainActor private final class LockScreenPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        // `defer: false` gives the panel a window number now, which the SkyLight call needs.
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isReleasedWhenClosed = false
        // The default `true` would hide the panel the moment the screen locks.
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
    }
}
