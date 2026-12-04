import AppKit
import SpeakerCore
import SwiftUI

/// App and Shairport Sync build information.
struct AboutPane: View {
    let model: AppModel

    private let cubiSpeakerURL = URL(string: "https://github.com/cubi-dev/cubi-speaker")!
    private let shairportURL = URL(string: "https://github.com/mikebrady/shairport-sync")!

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    Text(verbatim: appName)
                        .font(.title3.weight(.semibold))
                    Text("Version \(shortVersion) (\(buildNumber))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }

            Section {
                LabeledContent("Shairport Sync") {
                    Text(verbatim: shairportVersion)
                }

                LabeledContent("Features") {
                    Text(verbatim: shairportFeatures)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }

                LabeledContent("AirPlay mode") {
                    Text("Classic (AirPlay 1)")
                }
            }

            Section {
                Link("cubi-speaker on GitHub", destination: cubiSpeakerURL)
                Link("Shairport Sync on GitHub", destination: shairportURL)
            }
        }
        .formStyle(.grouped)
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? String(localized: "cubi speaker")
    }

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    private var shairportVersion: String {
        guard let build = model.shairportBuild else {
            return String(localized: "Not found")
        }
        let version = build.version
        return "\(version.major).\(version.minor).\(version.patch)"
    }

    private var shairportFeatures: String {
        guard let build = model.shairportBuild else {
            return String(localized: "Not found")
        }
        return build.features.isEmpty
            ? String(localized: "None")
            : build.features.sorted().joined(separator: ", ")
    }
}
