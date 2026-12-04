import AppKit

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var terminationStarted = false
    private var settingsWindowController: SettingsWindowController?
    private var notchPanelController: NotchPanelController?
    private var lockScreenMonitor: LockScreenMonitor?
    private var lockScreenPanelController: LockScreenPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()

        let notchController = NotchPanelController(model: model)
        notchPanelController = notchController
        notchController.update(from: model)
        model.addStateObserver { [weak notchController, weak model] in
            guard let model else { return }
            notchController?.update(from: model)
        }

        let monitor = LockScreenMonitor()
        let lockController = LockScreenPanelController(model: model)
        lockScreenMonitor = monitor
        lockScreenPanelController = lockController
        lockController.update(isLocked: monitor.isLocked, model: model)
        monitor.onChange = { [weak monitor, weak lockController, weak model] in
            guard let monitor, let model else { return }
            lockController?.update(isLocked: monitor.isLocked, model: model)
        }
        model.addStateObserver { [weak monitor, weak lockController, weak model] in
            guard let monitor, let model else { return }
            lockController?.update(isLocked: monitor.isLocked, model: model)
        }
    }

    func showSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(model: model)
        }
        settingsWindowController?.show()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminationStarted else { return .terminateLater }
        terminationStarted = true
        Task { @MainActor in
            await model.prepareForTermination()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
