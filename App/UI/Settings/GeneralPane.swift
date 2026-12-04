import AppKit
import Combine
import os
import ServiceManagement
import SwiftUI

/// Launch at login, start-on-launch, and the Shairport Sync binary.
struct GeneralPane: View {
    let model: AppModel

    @State private var loginItemEnabled = false
    @State private var loginItemNeedsApproval = false
    @State private var loginItemFailed = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: loginItemBinding) {
                    Text("Launch at login")
                    if loginItemNeedsApproval {
                        Text("Needs approval")
                    } else if loginItemFailed {
                        Text("Couldn’t change the login item.")
                            .foregroundStyle(.red)
                    }
                }

                if loginItemNeedsApproval {
                    Button("Open Login Items…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .buttonStyle(.link)
                }

                Toggle("Turn speaker on when the app starts",
                       isOn: settingBinding(\.turnOnWhenAppStarts, model: model))
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Choose…") {
                            chooseBinary()
                        }
                        if model.settings.binaryPathOverride != nil {
                            Button("Reset") {
                                resetBinary()
                            }
                        }
                    }
                } label: {
                    Text("Shairport Sync path")
                    Text(model.detectedBinaryPath ?? String(localized: "Not found"))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshLoginItem)
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginItem()
        }
    }

    // MARK: - Login item

    private static let logger = Logger(subsystem: "dev.cubi.speaker", category: "settings")

    private var loginItemBinding: Binding<Bool> {
        Binding(
            get: { loginItemEnabled },
            set: { on in
                loginItemFailed = false
                do {
                    try LoginItem.setEnabled(on)
                } catch {
                    // SMAppService errors carry no personal data.
                    Self.logger.error("login item change failed: \(String(describing: error), privacy: .public)")
                    loginItemFailed = true
                }
                refreshLoginItem()
            }
        )
    }

    /// The live status, read when the pane appears and when the app becomes active again
    /// after the user finishes the approval in System Settings.
    private func refreshLoginItem() {
        switch LoginItem.status {
        case .enabled:
            loginItemEnabled = true
            loginItemNeedsApproval = false
        case .requiresApproval:
            loginItemEnabled = true
            loginItemNeedsApproval = true
        default:
            loginItemEnabled = false
            loginItemNeedsApproval = false
        }
    }

    // MARK: - Shairport Sync binary

    private func chooseBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        model.update { $0.binaryPathOverride = url.path }
        Task { await model.runPreflight() }
    }

    private func resetBinary() {
        model.update { $0.binaryPathOverride = nil }
        Task { await model.runPreflight() }
    }
}
