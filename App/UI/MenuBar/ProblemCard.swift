import AppKit
import SpeakerCore
import SwiftUI

/// One preflight blocker or the gave-up state: an icon, one sentence, one primary
/// action, and the child's last log behind "Details".
struct ProblemCard: View {
    let problem: SpeakerProblem
    let log: [String]
    let retry: () -> Void

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            action
            details
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.quaternary)
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    private var title: String {
        switch problem {
        case .notInstalled:
            String(localized: "Not installed")
        case .builtInReceiverOn:
            String(localized: "macOS AirPlay Receiver is on")
        case .builtInReceiverHoldsPort:
            String(localized: "macOS AirPlay Receiver still holds its port")
        case .otherInstance:
            String(localized: "Another Shairport Sync is running")
        case .gaveUp:
            String(localized: "Shairport Sync keeps stopping.")
        }
    }

    @ViewBuilder private var action: some View {
        switch problem {
        case .notInstalled:
            copyRow(command: "brew install shairport-sync")
        case .otherInstance:
            copyRow(command: "brew services stop shairport-sync")
        case .builtInReceiverOn:
            Button("Open AirDrop & Handoff") {
                SystemSettingsLink.open(
                    "x-apple.systempreferences:com.apple.AirDrop-Handoff-Settings.extension"
                )
            }
            .controlSize(.small)
        case .builtInReceiverHoldsPort:
            // Turning the receiver off does not free TCP 7000 until Control Center restarts.
            // The model checks again every 3 s and starts the speaker once the port is free.
            VStack(alignment: .leading, spacing: 6) {
                Text("Restart Control Center to free it. It reopens by itself; the speaker starts once the port is free.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                copyRow(command: "killall ControlCenter")
            }
        case .gaveUp:
            Button("Retry", action: retry)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
    }

    private func copyRow(command: String) -> some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            Spacer(minLength: 4)

            Button(copied ? String(localized: "Copied") : String(localized: "Copy")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
            .controlSize(.small)
            .disabled(copied)
        }
    }

    private var details: some View {
        DisclosureGroup {
            Group {
                if log.isEmpty {
                    Text("No log yet.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(log.suffix(20).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                }
            }
            .font(.system(.caption2, design: .monospaced))
            .padding(.top, 6)
            .padding(4)
        } label: {
            Text("Details")
                .font(.caption)
        }
    }
}

/// Opens System Settings at a pane, falling back to System Settings itself when a deep
/// link is not handled.
enum SystemSettingsLink {
    static func open(_ deepLink: String, fallback: String = "x-apple.systempreferences:") {
        if let url = URL(string: deepLink), NSWorkspace.shared.open(url) { return }
        if let fallbackURL = URL(string: fallback) {
            NSWorkspace.shared.open(fallbackURL)
        }
    }
}
