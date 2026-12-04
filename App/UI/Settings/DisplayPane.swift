import AppKit
import Combine
import SpeakerCore
import SwiftUI

/// Notch behavior, menu bar title, notifications, and the lock screen.
struct DisplayPane: View {
    let model: AppModel

    @State private var hasNotch = NSScreen.hasNotch

    var body: some View {
        Form {
            Section {
                Toggle("Show in notch", isOn: settingBinding(\.showInNotch, model: model))

                Picker(selection: styleSelection) {
                    Text("Notch").tag(NotchStyle.notch)
                    Text("Island").tag(NotchStyle.island)
                } label: {
                    Text("Style")
                    if !hasNotch {
                        Text("This screen has no notch.")
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!hasNotch)

                Picker("Hide after", selection: hideAfterSelection) {
                    Text("Never").tag(nil as Int?)
                    Text("3 s").tag(Int?.some(3))
                    Text("6 s").tag(Int?.some(6))
                    Text("10 s").tag(Int?.some(10))
                }
            }

            Section {
                Toggle("Show song title in menu bar",
                       isOn: settingBinding(\.showTitleInMenuBar, model: model))

                Toggle("Notify when a device starts playing",
                       isOn: settingBinding(\.notifyWhenDeviceStarts, model: model))
            }

            Section {
                Toggle(isOn: settingBinding(\.showOnLockScreen, model: model)) {
                    Text("Show on lock screen")
                    if !SkyLightBridge.shared.canDelegateToLockScreen {
                        Text("Not available on this macOS version")
                    }
                }
                .disabled(!SkyLightBridge.shared.canDelegateToLockScreen)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            hasNotch = NSScreen.hasNotch
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in
            hasNotch = NSScreen.hasNotch
        }
    }

    /// The spec forces Island when no screen has a notch, so that is what the picker shows.
    private var styleSelection: Binding<NotchStyle> {
        Binding(
            get: { hasNotch ? model.settings.notchStyle : .island },
            set: { style in
                model.update { $0.notchStyle = style }
            }
        )
    }

    private var hideAfterSelection: Binding<Int?> {
        Binding(
            get: { model.settings.hideAfterSeconds },
            set: { seconds in
                model.update { $0.hideAfterSeconds = seconds }
            }
        )
    }
}

private extension NSScreen {
    /// The notch exists only on the built-in display; its top safe-area inset is above 0.
    static var hasNotch: Bool {
        screens.contains { $0.safeAreaInsets.top > 0 }
    }
}
