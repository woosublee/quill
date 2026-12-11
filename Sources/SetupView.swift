import AppKit
import AVFoundation
import SwiftUI
import QuillDesignTokens
import QuillProviderCore
import UserNotifications

struct SetupView: View {
    /// Called with the Connections and Sync choices, applied once setup is done.
    var onComplete: @MainActor (ConnectionsChoices.Selection) -> Void

    @EnvironmentObject private var appState: AppState

    private enum SetupStep: Int, CaseIterable {
        case welcome = 0
        case processing
        case permissions
        case connections
        case shortcut
        case ready
    }

    @State private var currentStep = SetupStep.welcome
    @State private var processingLocation: SetupFlow.ProcessingLocation?
    @State private var connectionsSelection = ConnectionsChoices.Selection()
    @State private var recordOnlyAudioSource: AudioRecordingSource?
    @State private var localModel = SetupFlow.LocalModel.default
    @State private var apiKeyInput = ""
    @State private var validatedAPIKey: String?
    @State private var isValidatingKey = false
    @State private var keyValidationError: String?
    @State private var cloudConsentRequest: CloudConsentRequest?
    @State private var micPermissionGranted = false
    @State private var accessibilityGranted = false
    @State private var notificationAuthorizationStatus: UNAuthorizationStatus = .notDetermined
    @State private var permissionTimer: Timer?
    @State private var permissionsChangedBeforeCompletion = false
    @State private var holdShortcutValidationMessage: String?
    @State private var isCapturingHoldShortcut = false
    @State private var toggleShortcutValidationMessage: String?
    @State private var isCapturingToggleShortcut = false
    /// Moves VoiceOver to the new step's title after Back or Continue.
    /// Only assistive technologies observe this focus.
    @AccessibilityFocusState private var isStepTitleFocused: Bool

    private var isCapturingShortcut: Bool {
        isCapturingHoldShortcut || isCapturingToggleShortcut
    }

    private var selectedPreset: SetupFlow.ProcessingPreset? {
        SetupFlow.processingPreset(
            location: processingLocation,
            localModel: localModel
        )
    }

    private var requiredPermissions: Set<SetupFlow.Permission> {
        guard let selectedPreset else { return [] }
        return SetupFlow.requiredPermissions(
            for: selectedPreset,
            audioSource: recordOnlyAudioSource ?? .microphone
        )
    }

    private var hasGrantedRequiredPermissions: Bool {
        guard let selectedPreset else { return false }
        return SetupFlow.canContinuePermissions(
            for: selectedPreset,
            recordOnlySource: recordOnlyAudioSource,
            grantedPermissions: Set(SetupFlow.Permission.allCases.filter(permissionGranted))
        )
    }

    private var trimmedAPIKey: String {
        apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAPIKeyValidated: Bool {
        !trimmedAPIKey.isEmpty && validatedAPIKey == trimmedAPIKey
    }

    private var notificationAuthorizationGranted: Bool {
        SetupFlow.isNotificationAuthorizationGranted(notificationAuthorizationStatus)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ScrollView {
                    currentStepView
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                        .frame(
                            minHeight: currentStep == .welcome ? max(0, geometry.size.height - 64) : 0,
                            alignment: .top
                        )
                        .padding(.horizontal, 32)
                        .padding(.vertical, 32)
                }
            }

            Divider()

            ZStack {
                stepIndicator

                HStack {
                    if currentStep != .welcome {
                        Button("Back") {
                            keyValidationError = nil
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentStep = previousStep(currentStep)
                            }
                        }
                        .disabled(isValidatingKey)
                    }

                    Spacer()

                    Button(primaryButtonTitle) {
                        performPrimaryAction()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinueFromCurrentStep)
                }
            }
            .padding(.horizontal, QuillSpacing.space24)
            .padding(.vertical, QuillSpacing.space16)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 560, minHeight: 600)
        .cloudConsentSheet($cloudConsentRequest, appState: appState)
        .onAppear {
            apiKeyInput = appState.apiKey
            // A re-run starts from what's on now.
            connectionsSelection.wantsMCP = appState.isMCPServerEnabled
            connectionsSelection.mcpWasOn = appState.isMCPServerEnabled
            appState.refreshNativeWhisperInstallStatus()
            refreshPermissionStatuses()
            restoreSavedProgress()
        }
        .onDisappear {
            permissionTimer?.invalidate()
            appState.resumeHotkeyMonitoringAfterShortcutCapture()
        }
        .onChange(of: currentStep) { step in
            if step == .permissions {
                // Screen Recording can be granted here, or straight in
                // System Settings, and either relaunches Quill (#516).
                saveProgress()
                startPermissionPolling()
            } else {
                permissionTimer?.invalidate()
            }
            focusStepTitleForVoiceOver()
        }
        .onChange(of: micPermissionGranted) { granted in
            announcePermissionGranted(granted, "Microphone access granted")
        }
        .onChange(of: accessibilityGranted) { granted in
            announcePermissionGranted(granted, "Accessibility access granted")
        }
        .onChange(of: appState.hasSpeechRecognitionPermission) { granted in
            announcePermissionGranted(granted, "Speech Recognition access granted")
        }
        .onChange(of: appState.hasScreenRecordingPermission) { granted in
            announcePermissionGranted(granted, "Screen & System Audio Recording access granted")
        }
        .onChange(of: notificationAuthorizationGranted) { granted in
            announcePermissionGranted(granted, "Notifications allowed")
        }
        .onChange(of: isCapturingShortcut) { isCapturing in
            if isCapturing {
                appState.suspendHotkeyMonitoringForShortcutCapture()
            } else {
                appState.resumeHotkeyMonitoringAfterShortcutCapture()
            }
        }
        .onChange(of: appState.nativeWhisperInstallStatus) { status in
            handleNativeWhisperStatusChange(status)
        }
        .onChange(of: appState.isInstallingNativeWhisper) { isInstalling in
            if !isInstalling {
                handleNativeWhisperStatusChange(appState.nativeWhisperInstallStatus)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStatuses()
        }
    }

    @ViewBuilder
    private var currentStepView: some View {
        switch currentStep {
        case .welcome:
            welcomeStep
        case .processing:
            processingStep
        case .permissions:
            permissionsStep
        case .connections:
            connectionsStep
        case .shortcut:
            shortcutStep
        case .ready:
            readyStep
        }
    }

    var welcomeStep: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 20)

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Text("Meet Quill")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isStepTitleFocused)

                Text("Turn speech and meetings into notes — from anywhere on your Mac.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var processingStep: some View {
        VStack(spacing: 24) {
            stepHeader(
                icon: "waveform.and.magnifyingglass",
                title: "Choose how Quill works",
                description: "Select where your audio is processed. You can configure each feature independently later in Settings."
            )

            HStack(spacing: 12) {
                processingChoiceCard(
                    location: .recordOnly,
                    icon: "waveform",
                    title: "Record only",
                    detail: "No transcription · No model download"
                )
                processingChoiceCard(
                    location: .onThisMac,
                    icon: "desktopcomputer",
                    title: "On this Mac",
                    detail: "Private · Works offline · No API key"
                )
                processingChoiceCard(
                    location: .apiProvider,
                    icon: "cloud.fill",
                    title: "API Provider",
                    detail: "No model download · AI features available"
                )
            }

            if processingLocation == .recordOnly {
                Label(
                    "Save audio notes now. Transcribe them later if needed. No model download or API key required.",
                    systemImage: "checkmark.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                .cornerRadius(12)

                recordOnlySourceSelection
            } else if processingLocation == .onThisMac {
                localProcessingDetails
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else if processingLocation == .apiProvider {
                apiProcessingDetails
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 1.0), value: processingLocation)
    }

    private var recordOnlySourceSelection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Audio Source")
                .font(.subheadline.weight(.semibold))
            Text("Choose what Quill records.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(AudioRecordingSource.allCases) { source in
                Button {
                    recordOnlyAudioSource = source
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: recordOnlyAudioSource == source ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(recordOnlyAudioSource == source ? Color.accentColor : .secondary)
                            .accessibilityHidden(true)
                        Text(localizedCatalogString(source.titleKey))
                            .font(.callout)
                        Spacer()
                    }
                    .padding(12)
                    .background(
                        recordOnlyAudioSource == source
                            ? Color.accentColor.opacity(0.08)
                            : Color(nsColor: .controlBackgroundColor)
                    )
                    .cornerRadius(8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(recordOnlyAudioSource == source ? Text("Selected") : Text("Not selected"))
            }

            if recordOnlyAudioSource == .systemAudio {
                Text("Record Mac audio without using the microphone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        .cornerRadius(12)
    }

    private var localProcessingDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transcription model")
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 8) {
                Button {
                    selectAppleSpeech()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: localModel == .appleSpeech ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(localModel == .appleSpeech ? Color.accentColor : .secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apple Speech")
                                .font(.callout.weight(localModel == .appleSpeech ? .semibold : .regular))
                            Text("Built in · Start instantly")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Label("Ready", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(QuillColor.statusDone)
                    }
                    .padding(12)
                    .background(
                        localModel == .appleSpeech
                            ? Color.accentColor.opacity(0.08)
                            : Color(nsColor: .controlBackgroundColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                localModel == .appleSpeech
                                    ? Color.accentColor.opacity(0.3)
                                    : Color.clear,
                                lineWidth: 1
                            )
                    )
                    .cornerRadius(8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(localModel == .appleSpeech ? Text("Selected") : Text("Not selected"))

                NativeWhisperModelRowView(
                    isSelected: localModel == .nativeWhisper,
                    onSelect: {
                        localModel = .nativeWhisper
                    },
                    onDownloadStarted: {
                        processingLocation = .onThisMac
                        localModel = .appleSpeech
                    }
                )
                .environmentObject(appState)

                ForEach(appState.localAITranscriptionChoices) { choice in
                    if case .localAI(let modelID) = choice,
                       let model = LocalAIModelCatalog.model(id: modelID) {
                        localAITranscriptionCard(model)
                    }
                }
            }

            Label(
                "Transcription runs locally. AI cleanup and context-aware output stay off until compatible local models are configured.",
                systemImage: "info.circle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.07))
            .cornerRadius(8)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        .cornerRadius(12)
    }

    private var apiProcessingDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("API Key")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                SecureField("Enter your Groq API key", text: $apiKeyInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .disabled(isValidatingKey)
                    .onChange(of: apiKeyInput) { _ in
                        validatedAPIKey = nil
                        keyValidationError = nil
                    }

                Button(isValidatingKey ? "Validating..." : "Validate") {
                    validateAPIKey()
                }
                .disabled(trimmedAPIKey.isEmpty || isValidatingKey)
            }

            apiValidationStatus
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var apiValidationStatus: some View {
        if isValidatingKey {
            Label("Validating provider access…", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if isAPIKeyValidated {
            Label(
                "API key validated. Cloud transcription and AI features are ready.",
                systemImage: "checkmark.circle.fill"
            )
            .font(.caption)
            .foregroundStyle(QuillColor.statusDone)
        } else if let keyValidationError {
            Label(keyValidationError, systemImage: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(QuillColor.issueError)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Uses Quill's default Groq configuration. Advanced providers remain in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func selectProcessingLocation(_ location: SetupFlow.ProcessingLocation) {
        processingLocation = location
        if location == .apiProvider {
            appState.cancelNativeWhisperAutoSelection()
        }
        if location != .onThisMac {
            appState.cancelLocalAITranscriptionAutoSelection()
        }
    }

    private func selectAppleSpeech() {
        localModel = .appleSpeech
        appState.cancelNativeWhisperAutoSelection()
        appState.cancelLocalAITranscriptionAutoSelection()
    }

    var permissionsStep: some View {
        VStack(spacing: 24) {
            stepHeader(
                icon: "checkmark.shield.fill",
                title: "Allow Quill to work",
                description: "Required permissions depend on your recording setup. Optional permissions can be enabled later."
            )

            if permissionsChangedBeforeCompletion {
                Label(
                    "Permissions changed. Allow the required access to finish setup.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Required")
                    .font(.headline)

                if requiredPermissions.contains(.microphone) {
                    permissionRow(
                        title: "Microphone",
                        description: "Record your voice and other selected audio inputs.",
                        icon: "mic.fill",
                        granted: micPermissionGranted,
                        actionTitle: String(localized: "Grant Access"),
                        action: requestMicrophonePermission
                    )
                }

                if requiredPermissions.contains(.screenRecording) {
                    screenRecordingPermissionRow
                }

                if requiredPermissions.contains(.speechRecognition) {
                    permissionRow(
                        title: "Speech Recognition",
                        description: "Required by Apple Speech for live transcription.",
                        icon: "waveform.badge.mic",
                        granted: appState.hasSpeechRecognitionPermission,
                        actionTitle: String(localized: "Grant Access"),
                        action: { appState.requestSpeechRecognitionAccess() }
                    )
                }
            }

            if selectedPreset == .recordOnly, recordOnlyAudioSource == .systemAudio {
                Text("Microphone access is not needed for System Audio. Quill will ask when you start a recording that uses the microphone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Optional")
                        .font(.headline)
                    Text("Can be enabled later")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                permissionRow(
                    title: "Accessibility",
                    description: "Enables automatic paste and Edit Mode when you turn them on.",
                    icon: "hand.raised.fill",
                    granted: accessibilityGranted,
                    actionTitle: String(localized: "Open Settings"),
                    action: appState.openAccessibilitySettings
                )

                if !requiredPermissions.contains(.screenRecording) {
                    screenRecordingPermissionRow
                }

                permissionRow(
                    title: "Notifications",
                    description: "Shows calendar recording reminders before meetings.",
                    icon: "bell.fill",
                    granted: notificationAuthorizationGranted,
                    actionTitle: SetupFlow.notificationPermissionActionTitle(
                        for: notificationAuthorizationStatus
                    ),
                    action: handleNotificationPermissionAction
                )
            }
        }
        .onAppear {
            refreshPermissionStatuses()
            startPermissionPolling()
        }
        .onDisappear {
            permissionTimer?.invalidate()
        }
    }

    var connectionsStep: some View {
        VStack(spacing: 24) {
            stepHeader(
                icon: "icloud",
                title: "Connections and Sync",
                description: "Turn on only what you want to use. You can change these later in Settings."
            )
            ConnectionsChoicesView(selection: $connectionsSelection)
        }
    }

    var shortcutStep: some View {
        VStack(spacing: 24) {
            stepHeader(
                icon: "keyboard.fill",
                title: "Choose your shortcut",
                description: "Choose how you want to start and stop recording. You can change these shortcuts later in Settings."
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    ShortcutRoleSection(
                        role: .hold,
                        selection: appState.holdShortcut,
                        validationMessage: holdShortcutValidationMessage,
                        isCapturing: $isCapturingHoldShortcut,
                        onSelect: { binding in
                            holdShortcutValidationMessage = appState.setShortcut(binding, for: .hold)
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()

                    ShortcutRoleSection(
                        role: .toggle,
                        selection: appState.toggleShortcut,
                        validationMessage: toggleShortcutValidationMessage,
                        isCapturing: $isCapturingToggleShortcut,
                        onSelect: { binding in
                            toggleShortcutValidationMessage = appState.setShortcut(binding, for: .toggle)
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if appState.holdShortcut.usesFnKey || appState.toggleShortcut.usesFnKey {
                    Text("Tip: If Fn opens Emoji picker, go to System Settings > Keyboard and change \"Press fn key to\" to \"Do Nothing\".")
                        .font(.caption)
                        .foregroundStyle(QuillColor.issueWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(QuillSpacing.space16)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            .cornerRadius(12)

            if !appState.hasEnabledHoldShortcut && !appState.hasEnabledToggleShortcut {
                Label(
                    "Enable at least one recording shortcut to continue.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(QuillColor.issueWarning)
            }

            Label(
                "Paste Again, Recording Cancel, and other shortcuts remain available in Settings.",
                systemImage: "command"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    var readyStep: some View {
        VStack(spacing: 24) {
            stepHeader(
                icon: "checkmark.circle.fill",
                title: "You're ready",
                description: "Use either recording shortcut anywhere on your Mac to start your first recording."
            )

            VStack(spacing: 10) {
                summaryRow(
                    icon: "waveform",
                    title: "Processing",
                    detail: processingSummary
                )
                if selectedPreset == .recordOnly, let recordOnlyAudioSource {
                    summaryRow(
                        icon: "waveform",
                        title: "Audio Source",
                        detail: localizedCatalogString(recordOnlyAudioSource.titleKey)
                    )
                }
                if appState.hasEnabledHoldShortcut {
                    summaryRow(
                        icon: "keyboard",
                        title: "Hold to Talk",
                        detail: localizedCatalogFormat(
                            "Hold %@ to record",
                            appState.holdShortcut.displayName
                        )
                    )
                }
                if appState.hasEnabledToggleShortcut {
                    summaryRow(
                        icon: "switch.2",
                        title: "Tap to Toggle",
                        detail: localizedCatalogFormat(
                            "Tap %@ to start and stop",
                            appState.toggleShortcut.displayName
                        )
                    )
                }
                summaryRow(
                    icon: "circle.dashed",
                    title: "Optional permissions",
                    detail: optionalPermissionsSummary
                )
            }
        }
    }

    private func stepHeader(
        icon: String,
        title: LocalizedStringKey,
        description: LocalizedStringKey
    ) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isStepTitleFocused)

            Text(description)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func processingChoiceCard(
        location: SetupFlow.ProcessingLocation,
        icon: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey
    ) -> some View {
        let isSelected = processingLocation == location
        return Button {
            selectProcessingLocation(location)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.title2)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    Spacer()
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .padding(16)
            .background(isSelected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .cornerRadius(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isSelected ? Text("Selected") : Text("Not selected"))
    }

    private var screenRecordingPermissionRow: some View {
        permissionRow(
            title: "Screen & System Audio Recording",
            description: "Enables System Audio recording and optional screen context.",
            icon: "camera.viewfinder",
            granted: appState.hasScreenRecordingPermission,
            actionTitle: String(localized: "Grant Access"),
            action: {
                // Granting it makes macOS quit and reopen Quill (#516).
                saveProgress()
                appState.requestScreenCapturePermission()
            }
        )
    }

    private func permissionRow(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        icon: String,
        granted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(QuillColor.statusDone)
            } else {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(9)
    }

    private func summaryRow(
        icon: String,
        title: LocalizedStringKey,
        detail: String
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .frame(width: 28)
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
    }

    private var stepIndicator: some View {
        HStack(spacing: 8) {
            ForEach(SetupStep.allCases, id: \.rawValue) { step in
                Circle()
                    .fill(step == currentStep ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text(
                localizedCatalogFormat(
                    "Step %d of %d",
                    currentStep.rawValue + 1,
                    SetupStep.allCases.count
                )
            )
        )
    }

    private var primaryButtonTitle: LocalizedStringKey {
        currentStep == .ready ? "Get Started" : "Continue"
    }

    private var canContinueFromCurrentStep: Bool {
        canContinue(from: currentStep)
    }

    private func canContinue(from step: SetupStep) -> Bool {
        switch step {
        case .welcome:
            return !isValidatingKey
        case .ready:
            // A resume passes Processing on the choice alone, so the
            // model must be ready before setup finishes.
            return !isValidatingKey && isSelectedModelReady
        case .shortcut:
            return !isCapturingShortcut
                && (appState.hasEnabledHoldShortcut || appState.hasEnabledToggleShortcut)
        case .processing:
            guard let selectedPreset else { return false }
            switch selectedPreset {
            case .recordOnly:
                return SetupFlow.hasRequiredAudioSource(
                    for: selectedPreset,
                    recordOnlySource: recordOnlyAudioSource
                )
            case .localAppleSpeech:
                return true
            case .localNativeWhisper, .localAIModel:
                return isSelectedModelReady
            case .apiStandard:
                return isAPIKeyValidated && !isValidatingKey
            }
        case .permissions:
            return hasGrantedRequiredPermissions
        case .connections:
            return true
        }
    }

    /// A downloaded model's install state; other presets need no model.
    private var isSelectedModelReady: Bool {
        switch selectedPreset {
        case .localNativeWhisper:
            return appState.nativeWhisperInstallStatus == .ready
                && !appState.isInstallingNativeWhisper
        case .localAIModel(let id):
            return appState.isLocalAITranscriptionModelReady(id)
        case .recordOnly, .localAppleSpeech, .apiStandard, nil:
            return true
        }
    }

    private var processingSummary: String {
        switch selectedPreset {
        case .recordOnly:
            return localizedCatalogString("Record only · Audio notes")
        case .localAppleSpeech:
            if let pendingID = appState.pendingLocalAITranscriptionModelID,
               let model = LocalAIModelCatalog.model(id: pendingID) {
                return localizedCatalogFormat(
                    "On this Mac · Apple Speech · %@ is downloading and will become active when ready.",
                    model.displayName
                )
            }
            if appState.willAutoSelectNativeWhisperWhenReady {
                return localizedCatalogString(
                    "On this Mac · Apple Speech · Whisper is downloading and will become active when ready."
                )
            }
            return localizedCatalogString("On this Mac · Apple Speech")
        case .localNativeWhisper:
            return localizedCatalogFormat(
                "On this Mac · %@",
                NativeWhisperModelCatalog.recommended.displayName
            )
        case .localAIModel(let id):
            return localizedCatalogFormat(
                "On this Mac · %@",
                LocalAIModelCatalog.model(id: id)?.displayName ?? id
            )
        case .apiStandard:
            return localizedCatalogString("API Provider · Standard")
        case nil:
            return localizedCatalogString("Choose a processing option")
        }
    }

    private var optionalPermissionsSummary: String {
        if requiredPermissions.contains(.screenRecording) {
            return notificationAuthorizationGranted
                ? localizedCatalogString("Notifications are enabled.")
                : localizedCatalogString("Notifications can be enabled later.")
        }
        switch (appState.hasScreenRecordingPermission, notificationAuthorizationGranted) {
        case (true, true):
            return localizedCatalogString("Screen Recording and Notifications are enabled.")
        case (true, false):
            return localizedCatalogString("Screen Recording is enabled. Notifications can be added later.")
        case (false, true):
            return localizedCatalogString("Notifications are enabled. Screen Recording can be added later.")
        case (false, false):
            return localizedCatalogString("Screen Recording and Notifications can be enabled later.")
        }
    }

    private func performPrimaryAction() {
        if currentStep == .ready {
            if selectedPreset == .recordOnly {
                guard let recordOnlyAudioSource else {
                    currentStep = .processing
                    return
                }
                refreshPolledPermissionStatuses()
                guard hasGrantedRequiredPermissions else {
                    permissionsChangedBeforeCompletion = true
                    currentStep = .permissions
                    return
                }
                appState.selectAudioSource(recordOnlyAudioSource)
            }
            SetupFlow.clearSavedProgress(in: .standard)
            // Both choices apply together once setup is done.
            onComplete(connectionsSelection)
            return
        }

        if currentStep == .processing, let selectedPreset {
            appState.applySetupProcessingPreset(selectedPreset)
        }
        permissionsChangedBeforeCompletion = false

        withAnimation(.easeInOut(duration: 0.2)) {
            currentStep = nextStep(currentStep)
        }
    }

    /// Keeps the step and choices so far for the relaunch that granting
    /// Screen Recording causes (#516). Saved on reaching Permissions, after
    /// the choices were applied, and again on Grant Access.
    private func saveProgress() {
        SetupFlow.saveProgress(
            SetupFlow.SavedProgress(
                step: currentStep.rawValue,
                processingLocation: processingLocation,
                localModel: localModel,
                recordOnlyAudioSourceID: recordOnlyAudioSource?.id,
                wantsICloudSync: connectionsSelection.wantsICloudSync,
                wantsMCP: connectionsSelection.wantsMCP,
                savedAt: Date()
            ),
            to: .standard
        )
    }

    /// Fills in the saved choices once, then reopens at the saved step, or
    /// at the first step that can't be passed any more, such as a
    /// permission taken back. The step is chosen on the next turn, once the
    /// restored choices are in place, and only if the user hasn't moved on.
    private func restoreSavedProgress() {
        let saved = SetupFlow.loadSavedProgress(from: .standard)
        SetupFlow.clearSavedProgress(in: .standard)
        guard let saved, saved.isRecent(now: Date()) else { return }
        processingLocation = saved.processingLocation
        localModel = saved.localModel
        recordOnlyAudioSource = saved.recordOnlyAudioSource
        connectionsSelection.wantsICloudSync = saved.wantsICloudSync ?? false
        connectionsSelection.wantsMCP = saved.wantsMCP ?? connectionsSelection.wantsMCP
        DispatchQueue.main.async {
            guard currentStep == .welcome else { return }
            let step = SetupFlow.resumeStep(
                savedStep: saved.step,
                lastStep: SetupStep.ready.rawValue
            ) { rawValue in
                guard let step = SetupStep(rawValue: rawValue) else { return false }
                return canResume(past: step)
            }
            currentStep = SetupStep(rawValue: step) ?? .welcome
        }
    }

    /// Processing was passed and applied just before the relaunch, so only
    /// a choice is needed; model readiness and the API key check may still
    /// be loading. Later steps check live permissions and shortcuts.
    private func canResume(past step: SetupStep) -> Bool {
        guard step == .processing else { return canContinue(from: step) }
        guard let selectedPreset else { return false }
        return SetupFlow.hasRequiredAudioSource(
            for: selectedPreset,
            recordOnlySource: recordOnlyAudioSource
        )
    }

    private func previousStep(_ step: SetupStep) -> SetupStep {
        SetupStep(rawValue: step.rawValue - 1) ?? .welcome
    }

    private func nextStep(_ step: SetupStep) -> SetupStep {
        SetupStep(rawValue: step.rawValue + 1) ?? .ready
    }

    private func validateAPIKey() {
        let key = trimmedAPIKey
        guard !key.isEmpty else { return }

        isValidatingKey = true
        validatedAPIKey = nil
        keyValidationError = nil
        let baseURL = appState.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBaseURL = baseURL.isEmpty ? AppState.defaultAPIBaseURL : baseURL

        Task {
            let result = await TranscriptionService.checkAPIKey(
                key,
                baseURL: resolvedBaseURL
            )
            await MainActor.run {
                isValidatingKey = false
                if result == .valid {
                    // Asks before the key is saved for a provider without
                    // consent; cancelling a new key doesn't save it and
                    // clears the field (#693). A sheet that's already up
                    // keeps its own request.
                    guard cloudConsentRequest == nil else { return }
                    let savedKey = appState.apiKey
                    cloudConsentRequest = CloudConsentRequest.applying(
                        {
                            // Settings can change the URL while the sheet is
                            // up, so this reads it when consent is checked.
                            if $0.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                $0.apiBaseURL = AppState.defaultAPIBaseURL
                            }
                            $0.apiKey = key
                        },
                        appState: appState,
                        cancelNoteKey: key == savedKey
                            ? CloudConsentCopy.cancelChangesNothingKey
                            : CloudConsentCopy.cancelClearsKeyKey,
                        apply: {
                            appState.apiKey = key
                            validatedAPIKey = key
                        },
                        cancel: { apiKeyInput = key == savedKey ? savedKey : "" }
                    )
                } else {
                    keyValidationError = APIKeyCheckCopy.reason(for: result) ?? String(
                        localized: "Validation failed. Please check your API key and try again."
                    )
                }
            }
        }
    }

    /// Mirrors the Native Whisper card: select when installed, otherwise
    /// download while Apple Speech stays active, then switch when ready.
    /// A ready card is a real button so the keyboard and VoiceOver can select
    /// it; the identity button style keeps its look and click area unchanged.
    @ViewBuilder
    private func localAITranscriptionCard(_ model: LocalAIModel) -> some View {
        let isSelected = localModel == .localAIModel(id: model.id)
        let isReady = appState.isLocalAITranscriptionModelReady(model.id)
        // A real container, not a Group: a Group would copy `.onChange` onto
        // each branch, and the handler could miss the model ID change when
        // the card turns into a button the moment its download finishes.
        VStack(spacing: 0) {
            if isReady {
                Button {
                    localModel = .localAIModel(id: model.id)
                } label: {
                    localAITranscriptionCardContent(model, isSelected: isSelected, isReady: true)
                }
                .buttonStyle(SetupUnstyledCardButtonStyle())
                .accessibilityValue(isSelected ? Text("Selected") : Text("Not selected"))
            } else {
                // Not selectable until downloaded; Download stays its own control.
                localAITranscriptionCardContent(model, isSelected: isSelected, isReady: false)
            }
        }
        .onChange(of: appState.localAITranscriptionModelID) { selectedID in
            guard processingLocation != .recordOnly,
                  selectedID == model.id,
                  appState.isLocalAITranscriptionModelReady(model.id) else {
                return
            }
            processingLocation = .onThisMac
            localModel = .localAIModel(id: model.id)
        }
    }

    private func localAITranscriptionCardContent(
        _ model: LocalAIModel,
        isSelected: Bool,
        isReady: Bool
    ) -> some View {
        let state = appState.localAIInstallState(for: model)
        return HStack(spacing: 10) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.displayName)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                Text(model.localizedDescription())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if isReady {
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(QuillColor.statusDone)
            } else if state.isInstalling {
                Text(state.progress.localizedDisplayText())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button("Download") {
                    appState.selectLocalAITranscriptionModel(model.id)
                    processingLocation = .onThisMac
                    localModel = .appleSpeech
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.08)
                : Color(nsColor: .controlBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isSelected ? Color.accentColor.opacity(0.3) : Color.clear,
                    lineWidth: 1
                )
        )
        .cornerRadius(8)
        .contentShape(Rectangle())
    }

    /// Moves VoiceOver to the new step's heading once the step has appeared.
    /// Does nothing unless VoiceOver is running.
    private func focusStepTitleForVoiceOver() {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        isStepTitleFocused = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            isStepTitleFocused = true
        }
    }

    /// Announces a permission that became granted while the permissions step
    /// is showing. Assistive technologies only; nothing changes on screen.
    private func announcePermissionGranted(_ granted: Bool, _ messageKey: String) {
        // The permission guide announces grants it is waiting for itself.
        guard granted, currentStep == .permissions, !appState.isPermissionGuidePresented else { return }
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: localizedCatalogString(messageKey),
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    private func handleNativeWhisperStatusChange(_ status: NativeWhisperInstallStatus) {
        guard processingLocation != .recordOnly else { return }

        if status == .ready,
           case .nativeWhisper = appState.currentNoteBrowserTranscriptionChoice {
            processingLocation = .onThisMac
            localModel = .nativeWhisper
            return
        }

        if status != .ready,
           !appState.isInstallingNativeWhisper,
           localModel == .nativeWhisper {
            localModel = .appleSpeech
        }
    }

    private func permissionGranted(_ permission: SetupFlow.Permission) -> Bool {
        switch permission {
        case .microphone:
            return micPermissionGranted
        case .accessibility:
            return accessibilityGranted
        case .speechRecognition:
            return appState.hasSpeechRecognitionPermission
        case .screenRecording:
            return appState.hasScreenRecordingPermission
        }
    }

    private func refreshPermissionStatuses() {
        refreshPolledPermissionStatuses()
        refreshNotificationAuthorizationStatus()
    }

    private func refreshPolledPermissionStatuses() {
        micPermissionGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityGranted = AXIsProcessTrusted()
        appState.refreshSpeechRecognitionAuthorizationStatus()
        let screenGranted = CGPreflightScreenCaptureAccess()
        if appState.hasScreenRecordingPermission != screenGranted {
            appState.hasScreenRecordingPermission = screenGranted
        }
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            DispatchQueue.main.async {
                refreshPolledPermissionStatuses()
            }
        }
    }

    private func requestMicrophonePermission() {
        appState.requestMicrophoneAccess { granted in
            micPermissionGranted = granted
        }
    }

    private func handleNotificationPermissionAction() {
        if notificationAuthorizationStatus == .denied {
            if let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.notifications"
            ) {
                NSWorkspace.shared.open(url)
            }
        } else {
            Task {
                _ = await AppNotificationManager.shared.requestAuthorization()
                refreshNotificationAuthorizationStatus()
            }
        }
    }

    private func refreshNotificationAuthorizationStatus() {
        Task {
            let settings = await AppNotificationManager.shared.notificationSettings()
            await MainActor.run {
                notificationAuthorizationStatus = settings.authorizationStatus
            }
        }
    }
}

/// Renders a button's label exactly as-is, with no pressed or hover effect,
/// so a card that was clickable before looks and responds the same while
/// also becoming reachable by the keyboard and VoiceOver.
private struct SetupUnstyledCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
