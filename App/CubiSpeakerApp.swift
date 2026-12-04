import SwiftUI

@main
struct CubiSpeakerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            StatusPopover(model: appDelegate.model,
                          openSettings: { appDelegate.showSettings() })
        } label: {
            MenuBarLabel(model: appDelegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}
