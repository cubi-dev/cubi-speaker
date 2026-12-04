import AppKit
import SpeakerCore
import SwiftUI

/// Owns the notch panel: chooses the screen, keeps the window frame in step with what is drawn,
/// and applies the session, "Hide after", hover, and full-screen rules.
@MainActor final class NotchPanelController {
    private let model: AppModel
    private let panel: NotchPanel
    private let presentation = NotchPresentation()

    private var environmentTokens: [NSObjectProtocol] = []
    private var hideTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var shrinkTask: Task<Void, Never>?
    private var shrinkTarget: NSRect?
    private var orderOutTask: Task<Void, Never>?
    /// The drawn surface's target rect in screen coordinates, without the overshoot margin.
    private var surfaceRect: NSRect?
    private var isHovering = false
    private var compactHidden = false
    private var sessionActive = false
    private var lastTrack: TrackIdentity?
    private var lastSettings: SpeakerSettings?

    init(model: AppModel) {
        self.model = model
        self.panel = NotchPanel()

        let hosting = NSHostingView(rootView: NotchView(model: model, presentation: presentation))
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting

        presentation.onHover = { [weak self] hovering in
            self?.setHovering(hovering)
        }
        observeEnvironment()
    }

    func update(from model: AppModel) {
        let settings = model.settings
        let display = model.nowPlaying.display

        applySettingsChanges(settings)

        if display.isActive, !sessionActive {
            sessionActive = true
            compactHidden = false
            isHovering = false
            lastTrack = TrackIdentity(display)
            restartHideTimer(seconds: settings.hideAfterSeconds)
        } else if !display.isActive, sessionActive {
            sessionActive = false
            compactHidden = false
            isHovering = false
            lastTrack = nil
            cancelHideTimer()
            collapseTask?.cancel()
        } else if sessionActive {
            let track = TrackIdentity(display)
            if track != lastTrack {
                // A new track shows compact again and restarts "Hide after".
                lastTrack = track
                compactHidden = false
                restartHideTimer(seconds: settings.hideAfterSeconds)
            }
        }

        guard let screen = targetScreen else {
            hideSurface(immediately: true)
            return
        }

        let hasNotch = screen.safeAreaInsets.top > 0
        let style: NotchStyle = hasNotch ? settings.notchStyle : .island
        let compact = compactFrame(screen: screen, style: style)
        let expanded = expandedFrame(screen: screen, style: style)
        let notch = notchFrame(screen: screen)

        // Sizes go in even while hidden, so the first reveal grows out of the right notch.
        presentation.style = style
        presentation.topInset = screen.safeAreaInsets.top
        presentation.compactSize = compact.size
        presentation.expandedSize = expanded.size
        presentation.hoverSize = notch.size

        let fullScreen = SkyLightBridge.shared.isFullScreenSpaceActive(on: screen)
        guard settings.showInNotch, display.isActive, !fullScreen else {
            hideSurface(immediately: fullScreen)
            return
        }

        let mode: NotchMode
        let frame: NSRect
        if isHovering {
            mode = .expanded(style)
            frame = expanded
        } else if !compactHidden {
            mode = .compact(style)
            frame = compact
        } else if style == .notch {
            mode = .hoverArea
            frame = notch
        } else {
            // Island style stays hidden until the next track.
            hideSurface()
            return
        }

        apply(mode: mode, target: frame)
    }

    /// The window frame never animates: the SwiftUI spring on the surface is the only motion.
    /// The window is the surface's target rect plus the overshoot margin. When the surface grows,
    /// the larger frame is set first so the spring has room inside it. When it shrinks, the
    /// surface closes first and the frame follows once the spring has settled.
    private func apply(mode: NotchMode, target: NSRect) {
        cancelPendingOrderOut()
        surfaceRect = target
        let frame = Self.windowFrame(for: target)
        let wasVisible = panel.isVisible
        let current = panel.frame
        let grows = !wasVisible || frame.width > current.width || frame.height > current.height
        presentation.growing = mode.rank > presentation.mode.rank

        if grows {
            cancelPendingShrink()
            // Defer the redraw to the next display cycle so the old mode is never drawn at the
            // larger size; the mode change below lands in the same frame.
            panel.setFrame(frame, display: false)
            if !wasVisible {
                // The hidden surface is invisible (black inside the hardware notch, or a clear
                // dot for the Island).
                panel.orderFrontRegardless()
            }
            // Lay the current mode out at the new frame before the mode changes. Otherwise the
            // recentering inside the wider window would land in the animated update, and the
            // surface would slide sideways from its old window position instead of growing
            // evenly from the center.
            panel.contentView?.layoutSubtreeIfNeeded()
            presentation.mode = mode
            return
        }

        if frame.width < current.width || frame.height < current.height {
            presentation.mode = mode
            // A new update that still wants the same smaller frame keeps the running delay;
            // anything else cancels it and, if needed, starts a fresh one.
            if shrinkTarget != frame {
                scheduleShrink(to: frame)
            }
            return
        }

        // Same size: the origin can still move (display plugged in or rearranged, a resolution
        // change, menu bar auto-hide), so apply the frame whenever it differs.
        cancelPendingShrink()
        if frame != current {
            panel.setFrame(frame, display: true)
        }
        presentation.mode = mode
    }

    private func scheduleShrink(to frame: NSRect) {
        shrinkTask?.cancel()
        shrinkTarget = frame
        shrinkTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.settleDelay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.shrinkTask = nil
            self.shrinkTarget = nil
            guard self.panel.isVisible else { return }
            self.panel.setFrame(frame, display: true)
        }
    }

    /// Long enough for the closing spring (response 0.36, damping 0.9) to come within a point of
    /// rest; what is left fits in the overshoot margin.
    private static let settleDelay: Duration = .milliseconds(500)

    /// The target rect widened by the overshoot margin on both sides and below. The top edge
    /// stays put: the surface hangs from it.
    private static func windowFrame(for target: NSRect) -> NSRect {
        let margin = NotchMetrics.overshootMargin
        return NSRect(x: target.minX - margin,
                      y: target.minY - margin,
                      width: target.width + 2 * margin,
                      height: target.height + margin)
    }

    private func cancelPendingShrink() {
        shrinkTask?.cancel()
        shrinkTask = nil
        shrinkTarget = nil
    }

    // MARK: - Settings and session bookkeeping

    private func applySettingsChanges(_ settings: SpeakerSettings) {
        guard let previous = lastSettings else {
            lastSettings = settings
            return
        }

        if previous.hideAfterSeconds != settings.hideAfterSeconds, sessionActive {
            compactHidden = false
            restartHideTimer(seconds: settings.hideAfterSeconds)
        }

        if !previous.showInNotch, settings.showInNotch, sessionActive {
            compactHidden = false
            restartHideTimer(seconds: settings.hideAfterSeconds)
        }

        if previous.showInNotch, !settings.showInNotch {
            isHovering = false
            collapseTask?.cancel()
        }

        lastSettings = settings
    }

    private func restartHideTimer(seconds: Int?) {
        hideTask?.cancel()
        hideTask = nil
        guard let seconds, seconds > 0 else { return }

        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.compactHidden = true
            self.update(from: self.model)
        }
    }

    private func cancelHideTimer() {
        hideTask?.cancel()
        hideTask = nil
    }

    // MARK: - Hover

    private func setHovering(_ hovering: Bool) {
        if hovering {
            collapseTask?.cancel()
            collapseTask = nil
            guard !isHovering else { return }
            isHovering = true
            update(from: model)
        } else {
            guard isHovering else { return }
            collapseTask?.cancel()
            // Resizing the panel under the pointer can emit a spurious exit before the new
            // tracking area sees the pointer again; give it a moment before collapsing.
            collapseTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                // Resizing can emit a spurious exit without a matching enter, and the real exit
                // may never come. Collapse only once the pointer is really outside the surface,
                // checking again until it is; a real enter cancels this task.
                // NSMouseInRect counts the top edge of an unflipped rect, where a pointer
                // pushed against the top of the screen sits; CGRect.contains does not.
                while let rect = self.surfaceRect, NSMouseInRect(NSEvent.mouseLocation, rect, false) {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    guard !Task.isCancelled else { return }
                }
                self.isHovering = false
                if self.compactHidden {
                    // The card was opened from the bare notch after "Hide after". Leaving it
                    // closes to compact, artwork and bars, for one more "Hide after" period,
                    // then hides again.
                    self.compactHidden = false
                    self.restartHideTimer(seconds: self.model.settings.hideAfterSeconds)
                }
                self.update(from: self.model)
            }
        }
    }

    // MARK: - Environment

    private func observeEnvironment() {
        let workspace = NSWorkspace.shared.notificationCenter
        let spaceToken = workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                               object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        environmentTokens = [spaceToken, screenToken]
    }

    private func refresh() {
        update(from: model)
    }

    // MARK: - Geometry

    private var targetScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private func notchFrame(screen: NSScreen) -> NSRect {
        NotchGeometry.notchRect(screen: screen.frame,
                                leftAuxWidth: screen.auxiliaryTopLeftArea?.width ?? 0,
                                rightAuxWidth: screen.auxiliaryTopRightArea?.width ?? 0,
                                topInset: screen.safeAreaInsets.top)
    }

    private func compactFrame(screen: NSScreen, style: NotchStyle) -> NSRect {
        switch style {
        case .notch:
            NotchGeometry.compactFrame(notch: notchFrame(screen: screen),
                                       sideWidth: NotchMetrics.compactSideWidth)
        case .island:
            NotchGeometry.islandFrame(visibleFrame: screen.visibleFrame,
                                      size: NotchMetrics.islandSize)
        }
    }

    private func expandedFrame(screen: NSScreen, style: NotchStyle) -> NSRect {
        switch style {
        case .notch:
            // The hardware notch occupies the top of the card; the content area below it is the
            // full 140 pt, so the frame grows by the inset.
            let size = CGSize(width: NotchMetrics.expandedSize.width,
                              height: NotchMetrics.expandedSize.height + screen.safeAreaInsets.top)
            return NotchGeometry.expandedFrame(notch: notchFrame(screen: screen), size: size)
        case .island:
            // Same top edge as the island capsule: 8 pt below the top of the visible frame.
            return NotchGeometry.islandFrame(visibleFrame: screen.visibleFrame,
                                             size: NotchMetrics.expandedSize)
        }
    }

    /// Closes the surface with the same spring as every other change (into the hardware notch,
    /// or down to a dot for the Island), then orders the panel out once it has settled. Full
    /// screen and a missing screen hide at once, with no motion, so the next reveal starts from
    /// the hidden shape.
    private func hideSurface(immediately: Bool = false) {
        isHovering = false
        surfaceRect = nil
        collapseTask?.cancel()
        collapseTask = nil
        cancelPendingShrink()
        if presentation.mode != .hidden {
            presentation.growing = false
            if immediately {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { presentation.mode = .hidden }
            } else {
                presentation.mode = .hidden
            }
        }
        guard panel.isVisible else { return }
        if immediately {
            cancelPendingOrderOut()
            panel.orderOut(nil)
        } else if orderOutTask == nil {
            orderOutTask = Task { [weak self] in
                do { try await Task.sleep(for: Self.settleDelay + .milliseconds(50)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.orderOutTask = nil
                self.panel.orderOut(nil)
            }
        }
    }

    private func cancelPendingOrderOut() {
        orderOutTask?.cancel()
        orderOutTask = nil
    }

    // MARK: - Track identity

    private struct TrackIdentity: Equatable {
        let title: String?
        let artist: String?
        let album: String?

        init(_ display: NowPlaying.DisplayState) {
            title = display.title
            artist = display.artist
            album = display.album
        }
    }
}
