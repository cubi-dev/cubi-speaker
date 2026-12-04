import AppKit

/// Tracks whether the screen is locked, from the distributed lock notifications, the workspace
/// session notifications, and the session dictionary at launch.
///
/// The distributed notifications need `.deliverImmediately`: an accessory app is never active,
/// and the default behavior would hold them until it is.
@MainActor final class LockScreenMonitor: NSObject {
    private(set) var isLocked: Bool
    /// Called whenever `isLocked` actually changes.
    var onChange: (() -> Void)?

    private var workspaceTokens: [NSObjectProtocol] = []

    override init() {
        isLocked = Self.sessionScreenIsLocked()
        super.init()
        observeLockNotifications()
        observeWorkspace()
    }

    private func observeLockNotifications() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(screenLocked(_:)),
                           name: Notification.Name("com.apple.screenIsLocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(screenUnlocked(_:)),
                           name: Notification.Name("com.apple.screenIsUnlocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        let resign = center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setLocked(true) }
        }
        let become = center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadFromSession() }
        }
        let wake = center.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                                      object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadFromSession() }
        }
        workspaceTokens = [resign, become, wake]
    }

    @objc private func screenLocked(_ notification: Notification) {
        setLocked(true)
    }

    @objc private func screenUnlocked(_ notification: Notification) {
        setLocked(false)
    }

    private func reloadFromSession() {
        setLocked(Self.sessionScreenIsLocked())
    }

    private func setLocked(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        onChange?()
    }

    /// `CGSSessionScreenIsLocked` from the session dictionary. A missing key or a nil dictionary
    /// means unlocked.
    private static func sessionScreenIsLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
