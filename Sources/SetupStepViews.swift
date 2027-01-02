import SwiftUI
import QuillDesignTokens
import QuillNoteSyncCore
import QuillProviderCore

// What each setup step shows under its title.

/// Every way to transcribe in one list, and Record only. Choosing applies
/// nothing: Continue does.
struct SetupTranscriptionChoices: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var controller: SetupController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let legacy = controller.legacyModel {
                row(verbatim: SetupText.fullName(of: legacy), detail: localizedCatalogString("What you use now"),
                    location: .onThisMac, model: legacy)
                divider
            }
            row("Apple Speech", detail: localizedCatalogString("Starts right away, nothing to download"),
                location: .onThisMac, model: .appleSpeech)
            divider
            ForEach(downloadableModels, id: \.name) { model in
                row(verbatim: model.name, detail: model.detail, location: .onThisMac, model: model.preset)
                divider
            }
            row("My API key", detail: localizedCatalogString("Sends audio to a service like Groq to transcribe"),
                location: .apiProvider, model: nil)
            divider
            row("Record only", detail: localizedCatalogString("Saves the sound, and transcribes when you want"),
                location: .recordOnly, model: nil)
            if controller.processingLocation == .recordOnly { audioSource }
        }
        .modifier(SetupCardBackground())
        .clipShape(RoundedRectangle(cornerRadius: QuillRadius.radius12, style: .continuous))
        .animation(reduceMotion ? nil : QuillCurve.setupChoice.animation, value: controller.processingLocation)
    }

    private struct DownloadableModel {
        let name: String
        let detail: String
        let bytes: Int64
        let preset: SetupFlow.LocalModel
    }

    /// Whisper and the ones this Mac has the memory for, in the order every
    /// model list uses.
    private var downloadableModels: [DownloadableModel] {
        let whisper = NativeWhisperModelCatalog.recommended
        let local = appState.localAITranscriptionChoices.compactMap { choice -> DownloadableModel? in
            guard case .localAI(let id) = choice, let model = LocalAIModelCatalog.model(id: id) else { return nil }
            return DownloadableModel(
                name: model.displayName, detail: Self.detail(of: model),
                bytes: model.approximateBytes, preset: .localAIModel(id: id))
        }
        return ModelListOrder.lightestFirst([DownloadableModel(
            name: whisper.displayName, detail: whisper.localizedDescription(),
            bytes: whisper.approximateBytes, preset: .nativeWhisper
        )] + local) { $0.bytes }
    }

    /// Shorter than in Settings where a line there talks about more than
    /// transcription.
    private static func detail(of model: LocalAIModel) -> String {
        switch model.id {
        case "gemma-4-e4b-it": return localizedCatalogString("One download for transcription and summaries")
        case "qwen3-asr-1.7b": return localizedCatalogString("More accurate than 0.6B, but larger and slower")
        default: return model.localizedDescription()
        }
    }

    private var divider: some View {
        Rectangle().fill(SetupColor.hairline).frame(height: 1)
    }

    private func row(
        _ title: LocalizedStringKey, detail: String, location: SetupFlow.ProcessingLocation, model: SetupFlow.LocalModel?
    ) -> some View {
        row(Text(title), detail: detail, location: location, model: model)
    }

    private func row(
        verbatim title: String, detail: String, location: SetupFlow.ProcessingLocation, model: SetupFlow.LocalModel?
    ) -> some View {
        row(Text(verbatim: title), detail: detail, location: location, model: model)
    }

    /// A real button, so the keyboard and VoiceOver choose it too.
    private func row(
        _ title: Text, detail: String, location: SetupFlow.ProcessingLocation, model: SetupFlow.LocalModel?
    ) -> some View {
        let isSelected = controller.processingLocation == location && (model == nil || model == controller.localModel)
        return Button {
            controller.processingLocation = location
            if let model { controller.localModel = model }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    title.font(.system(size: 14, weight: .semibold))
                    // One line in a list: no full stop.
                    Text(detail.hasSuffix(".") ? String(detail.dropLast()) : detail)
                        .font(.system(size: 12))
                        .foregroundStyle(SetupColor.detail)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                if let model, model != .appleSpeech, model != controller.legacyModel { downloadState(of: model) }
                SetupCheck(isSelected: isSelected)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background { Rectangle().fill(isSelected ? SetupColor.selectedFill : .clear) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected ? Text("Selected") : Text("Not selected"))
    }

    /// The download's size, how far it is, or nothing once it is here.
    @ViewBuilder
    private func downloadState(of model: SetupFlow.LocalModel) -> some View {
        let download = controller.system.download(model)
        Group {
            switch download.state {
            case .notDownloaded, .failed:
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.to.line").accessibilityLabel(Text("Download"))
                    Text(verbatim: SetupText.size(download.totalBytes))
                }
            case .downloading:
                Text(verbatim: SetupText.percent(download.fraction))
            case .ready:
                Text("Ready")
            }
        }
        .font(.system(size: 13).monospacedDigit())
        .foregroundStyle(SetupColor.detail)
        .fixedSize()
    }

    /// Record only needs to know what to record, since that decides the
    /// permission it needs: picked here, never assumed.
    private var audioSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose what Quill records.")
                .font(.system(size: 12))
                .foregroundStyle(SetupColor.detail)
            HStack(spacing: 6) {
                ForEach(AudioRecordingSource.allCases) { source in
                    let isSelected = controller.recordOnlyAudioSource == source
                    Button {
                        controller.recordOnlyAudioSource = source
                    } label: {
                        Text(localizedCatalogString(source.titleKey))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isSelected ? SetupColor.onInk : SetupColor.ink)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(SetupEdgedCapsule(
                                fill: isSelected ? SetupColor.ink : SetupColor.onInk,
                                edge: isSelected ? SetupColor.ink : SetupColor.ring
                            ))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityValue(isSelected ? Text("Selected") : Text("Not selected"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Rectangle().fill(SetupColor.selectedFill) }
    }
}

/// The provider's key, checked by Continue.
struct SetupAPIKeyField: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var controller: SetupController
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// Where the key goes: Groq, unless Settings already names another
    /// provider.
    private var providerName: String {
        let address = appState.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address != AppState.defaultAPIBaseURL else { return "Groq" }
        return URL(string: address)?.host ?? address
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localizedCatalogFormat("%@ API key", providerName))
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            SecureField("Enter your API key", text: $controller.apiKeyInput)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isFocused)
                .disabled(controller.isValidatingKey)
                .accessibilityLabel(Text(localizedCatalogFormat("%@ API key", providerName)))
                .padding(.horizontal, 14)
                .frame(height: 44)
                .modifier(SetupCardBackground())
            if let error = controller.keyValidationError {
                SetupNotice(text: Text(error), isError: true)
            }
            Text(localizedCatalogFormat(
                "The key is kept only in this Mac's Keychain. When you transcribe, the recorded sound is sent to %@.", providerName
            ))
            .font(.system(size: 13))
            .foregroundStyle(SetupColor.detail)
            .fixedSize(horizontal: false, vertical: true)
            if providerName == "Groq", let url = URL(string: "https://console.groq.com/keys") {
                Link("Create a key at Groq", destination: url)
                    .font(.system(size: 13, weight: .semibold))
                    .underline()
                    .foregroundStyle(SetupColor.ink)
            }
        }
        .onAppear { isFocused = true }
    }
}

/// The chosen model coming down while setup goes on.
struct SetupDownloadCard: View {
    @ObservedObject var controller: SetupController

    var body: some View {
        let download = controller.download
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                switch download.state {
                case .ready:
                    Text(localizedCatalogFormat("%@ is ready", SetupText.name(of: controller.localModel)))
                    Spacer()
                    SetupCheck(isSelected: true)
                case .failed(let reason):
                    Text(reason).foregroundStyle(QuillColor.issueError)
                case .downloading, .notDownloaded:
                    Text(localizedCatalogFormat("Downloading %@", SetupText.name(of: controller.localModel)))
                    Spacer()
                    Text(verbatim: SetupText.percent(download.fraction)).monospacedDigit()
                }
            }
            .font(.system(size: 15, weight: .semibold))
            if download.state != .ready {
                GeometryReader { proxy in
                    Capsule().fill(Color.primary.opacity(0.12))
                        .overlay(alignment: .leading) {
                            Capsule().fill(SetupColor.ink).frame(width: proxy.size.width * download.fraction)
                        }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
                HStack {
                    Text(verbatim: "\(SetupText.size(download.downloadedBytes)) / \(SetupText.size(download.totalBytes))")
                        .foregroundStyle(SetupColor.detail)
                        .monospacedDigit()
                    Spacer()
                    if case .failed = download.state {
                        Button("Try Again") { controller.retryDownload() }
                            .buttonStyle(.plain)
                            .fontWeight(.semibold)
                    } else {
                        Button("Stop") { controller.stopDownload() }
                            .buttonStyle(.plain)
                            .fontWeight(.semibold)
                    }
                }
                .font(.system(size: 13))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .modifier(SetupCardBackground(isSelected: true))
        .accessibilityElement(children: .contain)
    }
}

/// Microphone, and Speech Recognition for Apple Speech.
struct SetupMicrophonePermissions: View {
    @ObservedObject var controller: SetupController

    var body: some View {
        let situation = controller.situation
        VStack(spacing: 8) {
            if situation.requiredPermissions.contains(.microphone) {
                SetupPermissionRow(
                    title: "Microphone", detail: "Used to record your voice.",
                    status: controller.microphone, action: controller.requestMicrophone
                )
            }
            if situation.requiredPermissions.contains(.speechRecognition) {
                SetupPermissionRow(
                    title: "Speech Recognition", detail: "Used to turn speech into text as you talk.",
                    status: controller.system.speechRecognition(), action: controller.system.requestSpeechRecognition
                )
            }
            if SetupFlow.canContinueWithoutPermission(in: situation) {
                Text("Features that need these permissions stay off until you allow them in System Settings.")
                    .font(.system(size: 13))
                    .foregroundStyle(SetupColor.detail)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }
}

/// iCloud or Google Drive, and what turning it on stores there: the same
/// disclosure, guard, and turn-on as Settings › Sync (`SyncTurnOnModel`).
struct SetupSyncPlaces: View {
    @ObservedObject var model: SyncTurnOnModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                place(.iCloud, icon: "icloud", title: "iCloud", detail: "Saved to iCloud in your Apple Account")
                place(.googleDrive, icon: "externaldrive", title: "Google Drive", detail: "Saved to Drive in your Google account")
            }
            .disabled(model.isSigningIn || model.isStartingSync)
            SyncTurnOnBlockedNotice(model: model)
                .font(.system(size: 12))
            // Turning on is the consent to this (#530), so all of it shows.
            // Both places' texts take their room, so choosing one moves nothing.
            ZStack(alignment: .topLeading) {
                ForEach(NoteSyncDestination.allCases, id: \.self) { place in
                    SyncTurnOnDisclosure(model: model, place: place, hidesEmptyUpload: true)
                        .opacity(place == model.chosenPlace ? 1 : 0)
                        .accessibilityHidden(place != model.chosenPlace)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(SetupColor.detail)
            .padding(.horizontal, 4)
        }
    }

    private func place(
        _ place: NoteSyncDestination, icon: String, title: LocalizedStringKey, detail: LocalizedStringKey
    ) -> some View {
        let isSelected = model.chosenPlace == place
        return Button {
            model.chosenPlace = place
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(model.isSigningIn && isSelected ? "Finish signing in to Google in your browser." : detail)
                        .font(.system(size: 13)).foregroundStyle(SetupColor.detail)
                }
                Spacer(minLength: 8)
                SetupCheck(isSelected: isSelected)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .modifier(SetupCardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Hold and toggle side by side, each with its keys. Change Key opens the
/// choices Settings has.
struct SetupShortcutCards: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var controller: SetupController
    @State private var editing: EditedRole?

    private struct EditedRole: Identifiable {
        let role: ShortcutRole
        var id: String { role == .hold ? "hold" : "toggle" }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            card(role: .hold, binding: appState.holdShortcut,
                 title: "Records while you hold", detail: "Good for short dictation.\nLet go to finish.") {
                SetupLoop(period: 3, still: 0.7) { t in
                    Capsule().fill(Color.primary.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(SetupColor.recording)
                                .frame(width: 150 * setupPart(t, 0.1, 0.7))
                                .opacity(1 - setupPart(t, 0.75, 0.85))
                        }
                        .frame(width: 150, height: 6)
                }
            }
            card(role: .toggle, binding: appState.toggleShortcut,
                 title: "Press once to start", detail: "Good for long ones like meetings.\nPress again to finish.") {
                SetupLoop(period: 3, still: 0.5) { t in
                    Circle().fill(SetupColor.recording)
                        .frame(width: 10, height: 10)
                        .opacity(0.25 + 0.75 * (setupPart(t, 0.2, 0.26) - setupPart(t, 0.74, 0.8)))
                }
                .frame(height: 6)
            }
        }
        .frame(width: 520)
        .sheet(item: $editing) { edited in
            SetupShortcutSheet(controller: controller, role: edited.role)
                .environmentObject(appState)
        }
    }

    private func card<Meter: View>(
        role: ShortcutRole, binding: ShortcutBinding, title: LocalizedStringKey, detail: LocalizedStringKey,
        @ViewBuilder meter: () -> Meter
    ) -> some View {
        VStack(spacing: 16) {
            SetupKeycaps(binding: binding, isPressing: true)
            meter()
            VStack(spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(SetupColor.detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            Button("Change Key") { editing = EditedRole(role: role) }
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(SetupQuietButtonStyle(hasSurface: true))
                .accessibilityLabel(Text("Change Key") + Text(verbatim: ", ") + Text(localizedCatalogString(role.title)))
                .accessibilityValue(Text(verbatim: binding.isDisabled ? localizedCatalogString("Disabled") : binding.displayName))
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: QuillRadius.radius16, style: .continuous).strokeBorder(SetupColor.hairline))
    }
}

private struct SetupShortcutSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var controller: SetupController
    let role: ShortcutRole
    @State private var validationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if role == .hold {
                ShortcutRoleSection(
                    role: .hold,
                    selection: appState.holdShortcut,
                    validationMessage: validationMessage,
                    isCapturing: $controller.isCapturingHoldShortcut,
                    onSelect: { binding in
                        validationMessage = appState.setShortcut(binding, for: .hold)
                    }
                )
            } else {
                ShortcutRoleSection(
                    role: .toggle,
                    selection: appState.toggleShortcut,
                    validationMessage: validationMessage,
                    isCapturing: $controller.isCapturingToggleShortcut,
                    onSelect: { binding in
                        validationMessage = appState.setShortcut(binding, for: .toggle)
                    }
                )
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    // Return and Esc end a key being recorded first.
                    .disabled(controller.isCapturingShortcut)
            }
        }
        .padding(20)
        .frame(width: 420)
        .interactiveDismissDisabled(controller.isCapturingShortcut)
        .clearsInitialFocus { dismiss() }
        .onDisappear {
            controller.isCapturingHoldShortcut = false
            controller.isCapturingToggleShortcut = false
        }
    }
}

/// What to know about the keys chosen: the Fn tip, or that one must stay on.
struct SetupShortcutNotes: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var controller: SetupController

    var body: some View {
        if !controller.hasRecordingShortcut {
            SetupNotice(text: Text("Enable at least one recording shortcut to continue."))
        } else if appState.holdShortcut.usesFnKey || appState.toggleShortcut.usesFnKey {
            Text("If pressing fn opens the emoji picker, go to System Settings › Keyboard and set the fn key to “Do Nothing”.")
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(SetupColor.detail)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }
}

/// What was chosen, one line each.
struct SetupSummary: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var controller: SetupController

    private struct Line {
        let label: LocalizedStringKey
        let value: String
        var detail: String?
    }

    private var lines: [Line] {
        var lines = [transcription]
        if controller.processingLocation == .recordOnly, let source = controller.recordOnlyAudioSource {
            lines.append(Line(label: "Audio Source", value: localizedCatalogString(source.titleKey)))
        }
        lines.append(shortcut)
        lines.append(Line(label: "Calendar", value: localizedCatalogString(
            !controller.isCalendarConnected ? "Off" : controller.areRemindersOn ? "On, with meeting reminders" : "On"
        )))
        if controller.sync != nil {
            let place = NoteSyncDestinationPreference.current()
            let isOn = controller.isSyncOn
            lines.append(Line(
                label: "Sync",
                value: localizedCatalogString(!isOn ? "Off" : place == .googleDrive ? "Google Drive" : "iCloud"),
                detail: isOn && place == .googleDrive ? controller.system.signedInDriveEmail() : nil
            ))
        }
        return lines
    }

    /// How it transcribes now, and the model that takes over by itself.
    private var transcription: Line {
        var line = transcriptionInUse
        if let model = controller.modelTakingOver, line.detail == nil {
            line.detail = localizedCatalogFormat("Switches to %@ when the download finishes", SetupText.name(of: model))
        }
        return line
    }

    private var transcriptionInUse: Line {
        switch controller.processingLocation {
        case .recordOnly:
            return Line(label: "Transcription", value: localizedCatalogString("Record only"))
        case .apiProvider:
            return Line(label: "Transcription", value: localizedCatalogString("My API key"))
        case .onThisMac, nil:
            let model = controller.localModel
            switch controller.download.state {
            case .ready:
                return Line(label: "Transcription", value: SetupText.fullName(of: model))
            case .downloading, .notDownloaded, .failed:
                return Line(label: "Transcription", value: localizedCatalogString("Apple Speech"))
            }
        }
    }

    private var shortcut: Line {
        let hold = localizedCatalogFormat("Hold down %@", keys(appState.holdShortcut))
        let toggle = localizedCatalogFormat("Press %@", keys(appState.toggleShortcut))
        guard appState.hasEnabledHoldShortcut else { return Line(label: "Shortcut", value: toggle) }
        return Line(label: "Shortcut", value: hold, detail: appState.hasEnabledToggleShortcut ? toggle : nil)
    }

    private func keys(_ binding: ShortcutBinding) -> String {
        SetupKeycaps.labels(for: binding).joined(separator: " ")
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(line.label).foregroundStyle(SetupColor.detail)
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let detail = line.detail {
                            Text(verbatim: detail)
                                .font(.system(size: 12))
                                .foregroundStyle(SetupColor.detail)
                        }
                        Text(verbatim: line.value).fontWeight(.semibold)
                    }
                    .multilineTextAlignment(.trailing)
                }
                .font(.system(size: 14))
                .frame(minHeight: 38)
                .accessibilityElement(children: .combine)
                Rectangle().fill(SetupColor.hairline).frame(height: 1)
            }
        }
    }
}

@MainActor
enum SetupText {
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded(.down)))%"
    }

    /// Whisper's name in a sentence, or the model's own.
    static func name(of model: SetupFlow.LocalModel) -> String {
        model == .nativeWhisper ? "Whisper" : fullName(of: model)
    }

    static func fullName(of model: SetupFlow.LocalModel) -> String {
        switch model {
        case .appleSpeech: return localizedCatalogString("Apple Speech")
        case .nativeWhisper: return NativeWhisperModelCatalog.recommended.displayName
        case .localAIModel(let id): return LocalAIModelCatalog.model(id: id)?.displayName ?? id
        case .legacyMlxWhisper(let modelID): return TranscriptionModel.find(id: modelID).displayName
        }
    }
}
