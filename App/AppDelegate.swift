import AppKit

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let speaker = SpikeSpeaker()
    let lockSpike = LockSpike()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A child left by a crash or by Xcode's Stop. Task 14 moves this off the main thread.
        ShairportProcess.cleanUpOrphan(paths: .live)

        // `.deliverImmediately`: an accessory app is never active, and the default behavior
        // would hold these notifications until it is.
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(screenLocked(_:)),
                           name: Notification.Name("com.apple.screenIsLocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(screenUnlocked(_:)),
                           name: Notification.Name("com.apple.screenIsUnlocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
    }

    func applicationWillTerminate(_ notification: Notification) {
        speaker.terminateNow()
    }

    @objc private func screenLocked(_ notification: Notification) {
        lockSpike.screenLocked()
    }

    @objc private func screenUnlocked(_ notification: Notification) {
        lockSpike.screenUnlocked()
    }
}
