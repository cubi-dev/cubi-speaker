import AppKit
import SwiftUI

/// Owns the one Settings window and turns the accessory app into a regular one while it is open.
@MainActor final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel
    private var hasCentered = false

    init(model: AppModel) {
        self.model = model
        super.init(window: nil)

        let root = SettingsView(model: model) { [weak self] pane in
            self?.window?.title = pane.title
        }
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.title = SettingsPane.general.title
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 680, height: 460)
        window.setContentSize(NSSize(width: 680, height: 460))
        window.delegate = self
        self.window = window
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        if !hasCentered {
            window.center()
            hasCentered = true
        }
        // A MenuBarExtra app is an accessory with no Dock icon; a regular one comes forward.
        NSApp.setActivationPolicy(.regular)
        installMainMenuIfNeeded()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // The popover refreshes the probe on every open, even while the speaker is off;
        // the Settings panes show the detected path and build, so they need the same.
        Task { await model.runPreflight() }
    }

    func windowWillClose(_ notification: Notification) {
        // Closing keeps the window and its SwiftUI tree, so neither onDisappear nor a focus
        // change would fire. Ending field editing here lets the panes commit an unsaved draft.
        window?.makeFirstResponder(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - Main menu

    /// A MenuBarExtra app normally has no main menu, so ⌘C, ⌘V, and the other standard
    /// editing commands reach no responder. The window installs one before it is shown.
    private func installMainMenuIfNeeded() {
        let editTitle = String(localized: "Edit")
        if let mainMenu = NSApp.mainMenu,
           mainMenu.items.contains(where: { $0.submenu?.title == editTitle }) {
            return
        }

        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? ProcessInfo.processInfo.processName

        let mainMenu = NSMenu()

        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: String(localized: "About \(appName)"),
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Hide \(appName)"),
                        action: #selector(NSApplication.hide(_:)),
                        keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Quit \(appName)"),
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")

        let appItem = NSMenuItem()
        appItem.title = appName
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // ⌘W is the standard way to close a settings window.
        let fileMenu = NSMenu(title: String(localized: "File"))
        fileMenu.addItem(withTitle: String(localized: "Close"),
                         action: #selector(NSWindow.performClose(_:)),
                         keyEquivalent: "w")
        let fileItem = NSMenuItem()
        fileItem.title = fileMenu.title
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editMenu = NSMenu(title: editTitle)
        editMenu.addItem(withTitle: String(localized: "Undo"),
                         action: NSSelectorFromString("undo:"),
                         keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: String(localized: "Redo"),
                                    action: NSSelectorFromString("redo:"),
                                    keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"),
                         action: #selector(NSText.cut(_:)),
                         keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"),
                         action: #selector(NSText.copy(_:)),
                         keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"),
                         action: #selector(NSText.paste(_:)),
                         keyEquivalent: "v")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Select All"),
                         action: #selector(NSResponder.selectAll(_:)),
                         keyEquivalent: "a")

        let editItem = NSMenuItem()
        editItem.title = editTitle
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }
}
