import SpeakerCore
import SwiftUI

/// Name, password, starting volume, takeover, and output.
struct SpeakerPane: View {
    let model: AppModel

    @State private var nameDraft = ""
    @State private var passwordDraft = ""
    @State private var showsPassword = false
    @State private var volumeDraft = -24.0
    @State private var isDraggingVolume = false
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case name
        case password
    }

    var body: some View {
        Form {
            Section {
                nameRow
                Toggle("Require password", isOn: settingBinding(\.requirePassword, model: model))
                passwordRow
            }

            Section {
                volumeRow
                Toggle("Let other devices take over while playing",
                       isOn: settingBinding(\.allowTakeover, model: model))
                Picker("Output", selection: outputSelection) {
                    ForEach(model.outputPickerItems) { item in
                        switch item {
                        case .follow:
                            Text("Follow Mac output").tag(Self.followID)
                        case let .device(uid, name, isConnected):
                            if isConnected {
                                Text(name).tag(uid)
                            } else {
                                Text("\(name) (not connected)").tag(uid)
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            nameDraft = model.settings.speakerName
            passwordDraft = model.settings.password
            volumeDraft = model.settings.startingVolumeDB
        }
        .onChange(of: focus) { old, _ in
            if old == .name {
                commitName()
            } else if old == .password {
                commitPassword()
            }
        }
        .onDisappear {
            commitName()
            commitPassword()
            commitVolume()
        }
    }

    // MARK: - Name

    private var nameRow: some View {
        LabeledContent("Speaker name") {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Speaker name", text: $nameDraft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .name)
                    .onSubmit(commitName)

                ForEach(nameErrors.indices, id: \.self) { index in
                    Text(nameErrors[index].message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if model.machine.restartPending {
                    Text("Changes apply when playback stops.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var nameErrors: [SettingsError] {
        var draft = model.settings
        draft.speakerName = nameDraft
        return draft.validationErrors.filter { $0 != .passwordHasControlCharacters }
    }

    private func commitName() {
        guard nameDraft != model.settings.speakerName, nameErrors.isEmpty else { return }
        model.update { $0.speakerName = nameDraft }
    }

    // MARK: - Password

    private var passwordRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Password") {
                HStack(spacing: 6) {
                    Group {
                        if showsPassword {
                            TextField("Password", text: $passwordDraft)
                        } else {
                            SecureField("Password", text: $passwordDraft)
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .focused($focus, equals: .password)
                    .onSubmit(commitPassword)

                    Button {
                        showsPassword.toggle()
                    } label: {
                        Image(systemName: showsPassword ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showsPassword
                          ? String(localized: "Hide password")
                          : String(localized: "Show password"))
                    .accessibilityLabel(Text(showsPassword
                                             ? String(localized: "Hide password")
                                             : String(localized: "Show password")))

                    Button("Generate") {
                        generatePassword()
                    }
                }
                .disabled(!model.settings.requirePassword)
            }

            ForEach(passwordErrors.indices, id: \.self) { index in
                Text(passwordErrors[index].message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var passwordErrors: [SettingsError] {
        var draft = model.settings
        draft.password = passwordDraft
        return draft.validationErrors.filter { $0 == .passwordHasControlCharacters }
    }

    private func commitPassword() {
        guard passwordDraft != model.settings.password, passwordErrors.isEmpty else { return }
        model.update { $0.password = passwordDraft }
    }

    private func generatePassword() {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var generator = SystemRandomNumberGenerator()
        var generated = ""
        for _ in 0..<12 {
            generated.append(characters.randomElement(using: &generator) ?? "a")
        }
        passwordDraft = generated
        showsPassword = true
        commitPassword()
    }

    // MARK: - Volume and output

    private var volumeRow: some View {
        Slider(value: $volumeDraft, in: -30...0, step: 1) {
            Text("Starting volume")
            Text(volumeText)
                .monospacedDigit()
        } minimumValueLabel: {
            Text("Quiet")
        } maximumValueLabel: {
            Text("Loud")
        } onEditingChanged: { editing in
            isDraggingVolume = editing
            if !editing {
                commitVolume()
            }
        }
        .onChange(of: volumeDraft) {
            // Arrow keys and VoiceOver change the value without an editing begin/end pair.
            if !isDraggingVolume {
                commitVolume()
            }
        }
        .accessibilityValue(Text(volumeText))
    }

    private var volumeText: String {
        let value = Int(volumeDraft.rounded())
        return value == 0 ? String(localized: "0 dB") : String(localized: "−\(abs(value)) dB")
    }

    private func commitVolume() {
        guard volumeDraft != model.settings.startingVolumeDB else { return }
        model.update { $0.startingVolumeDB = volumeDraft }
    }

    private static let followID = "follow"

    private var outputSelection: Binding<String> {
        Binding(
            get: { model.settings.output?.uid ?? Self.followID },
            set: { uid in
                guard let item = model.outputPickerItems.first(where: { $0.id == uid }) else {
                    return
                }
                switch item {
                case .follow:
                    model.update { $0.output = nil }
                case let .device(uid, name, _):
                    model.update { $0.output = OutputDeviceRef(uid: uid, name: name) }
                }
            }
        )
    }
}

extension SettingsError {
    /// One sentence per case for the field that produced it.
    var message: String {
        switch self {
        case .nameEmpty:
            String(localized: "Enter a name.")
        case .nameTooLong(let bytes):
            String(localized: "Use 50 bytes or fewer (this name is \(bytes) bytes).")
        case .nameHasControlCharacters:
            String(localized: "Remove control characters from the name.")
        case .nameHasPercent:
            String(localized: "Remove “%” from the name.")
        case .passwordHasControlCharacters:
            String(localized: "Remove control characters from the password.")
        }
    }
}
