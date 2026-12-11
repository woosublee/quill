import SwiftUI
import QuillDesignTokens
import AppKit

private enum DictationShortcutCaptureTarget {
    case hold
    case toggle
    case recordingCancel
    case copyAgain
}

struct DictationShortcutEditor: View {
    @EnvironmentObject var appState: AppState

    let showsIntroText: Bool
    let onCaptureStateChange: ((Bool) -> Void)?

    @State private var activeCaptureTarget: DictationShortcutCaptureTarget?
    @State private var holdValidationMessage: String?
    @State private var toggleValidationMessage: String?
    @State private var cancelValidationMessage: String?
    @State private var copyAgainValidationMessage: String?

    init(showsIntroText: Bool = true, onCaptureStateChange: ((Bool) -> Void)? = nil) {
        self.showsIntroText = showsIntroText
        self.onCaptureStateChange = onCaptureStateChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsIntroText {
                Text("Hold to record, tap to start and stop, and press the toggle shortcut while holding to latch into tap mode. You can disable either workflow or turn both shortcuts off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.holdShortcut.isDisabled && appState.toggleShortcut.isDisabled {
                Label("Both dictation shortcuts are disabled.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(QuillColor.issueWarning)
            }

            ShortcutRoleSection(
                role: .hold,
                selection: appState.holdShortcut,
                validationMessage: holdValidationMessage,
                isCapturing: Binding(
                    get: { activeCaptureTarget == .hold },
                    set: { activeCaptureTarget = $0 ? .hold : nil }
                ),
                onSelect: { binding in
                    var messages = ShortcutValidationMessages(
                        hold: holdValidationMessage,
                        toggle: toggleValidationMessage,
                        recordingCancel: cancelValidationMessage,
                        copyAgain: copyAgainValidationMessage
                    )
                    messages.applySelectionResult(appState.setShortcut(binding, for: .hold), target: .hold)
                    holdValidationMessage = messages.hold
                    toggleValidationMessage = messages.toggle
                    cancelValidationMessage = messages.recordingCancel
                    copyAgainValidationMessage = messages.copyAgain
                }
            )

            ShortcutRoleSection(
                role: .toggle,
                selection: appState.toggleShortcut,
                validationMessage: toggleValidationMessage,
                isCapturing: Binding(
                    get: { activeCaptureTarget == .toggle },
                    set: { activeCaptureTarget = $0 ? .toggle : nil }
                ),
                onSelect: { binding in
                    var messages = ShortcutValidationMessages(
                        hold: holdValidationMessage,
                        toggle: toggleValidationMessage,
                        recordingCancel: cancelValidationMessage,
                        copyAgain: copyAgainValidationMessage
                    )
                    messages.applySelectionResult(appState.setShortcut(binding, for: .toggle), target: .toggle)
                    holdValidationMessage = messages.hold
                    toggleValidationMessage = messages.toggle
                    cancelValidationMessage = messages.recordingCancel
                    copyAgainValidationMessage = messages.copyAgain
                }
            )

            RecordingCancelShortcutSection(
                selection: appState.recordingCancelShortcut,
                savedBinding: appState.savedRecordingCancelShortcut,
                validationMessage: cancelValidationMessage,
                isCapturing: Binding(
                    get: { activeCaptureTarget == .recordingCancel },
                    set: { activeCaptureTarget = $0 ? .recordingCancel : nil }
                ),
                onSelect: { binding in
                    var messages = ShortcutValidationMessages(
                        hold: holdValidationMessage,
                        toggle: toggleValidationMessage,
                        recordingCancel: cancelValidationMessage,
                        copyAgain: copyAgainValidationMessage
                    )
                    messages.applySelectionResult(appState.setRecordingCancelShortcut(binding), target: .recordingCancel)
                    holdValidationMessage = messages.hold
                    toggleValidationMessage = messages.toggle
                    cancelValidationMessage = messages.recordingCancel
                    copyAgainValidationMessage = messages.copyAgain
                }
            )

            ShortcutRoleSection(
                role: .copyAgain,
                selection: appState.copyAgainShortcut,
                validationMessage: copyAgainValidationMessage,
                isCapturing: Binding(
                    get: { activeCaptureTarget == .copyAgain },
                    set: { activeCaptureTarget = $0 ? .copyAgain : nil }
                ),
                onSelect: { binding in
                    var messages = ShortcutValidationMessages(
                        hold: holdValidationMessage,
                        toggle: toggleValidationMessage,
                        recordingCancel: cancelValidationMessage,
                        copyAgain: copyAgainValidationMessage
                    )
                    messages.applySelectionResult(appState.setShortcut(binding, for: .copyAgain), target: .copyAgain)
                    holdValidationMessage = messages.hold
                    toggleValidationMessage = messages.toggle
                    cancelValidationMessage = messages.recordingCancel
                    copyAgainValidationMessage = messages.copyAgain
                }
            )

            Text("Custom shortcuts can use regular keys, modifier-only shortcuts, or modifier combinations.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: activeCaptureTarget) { target in
            onCaptureStateChange?(target != nil)
        }
        .onDisappear {
            onCaptureStateChange?(false)
        }
    }
}

struct ShortcutRoleSection: View {
    @EnvironmentObject var appState: AppState
    let role: ShortcutRole
    let selection: ShortcutBinding
    let validationMessage: String?
    @Binding var isCapturing: Bool
    let onSelect: (ShortcutBinding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localizedCatalogString(role.title))
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 6) {
                ShortcutPresetRow(
                    title: localizedCatalogString("Disabled"),
                    isSelected: selection.isDisabled,
                    action: { onSelect(.disabled) }
                )

                ForEach(role.pickerBindings(selection: selection)) { binding in
                    ShortcutPresetRow(
                        title: binding.selectionTitle,
                        isSelected: selection.id == binding.id,
                        action: { onSelect(binding) }
                    )
                }

                ShortcutCaptureRow(
                    savedBinding: appState.savedCustomShortcut(for: role),
                    isSelected: selection.isCustom,
                    isCapturing: $isCapturing,
                    onSelectSaved: onSelect,
                    onCapture: onSelect
                )
            }

            if let validationMessage, !validationMessage.isEmpty {
                Label(validationMessage, systemImage: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(QuillColor.issueError)
            }
        }
    }
}

struct RecordingCancelShortcutSection: View {
    let selection: ShortcutBinding
    let savedBinding: ShortcutBinding?
    let validationMessage: String?
    @Binding var isCapturing: Bool
    let onSelect: (ShortcutBinding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recording Cancel Shortcut")
                .font(.subheadline.weight(.semibold))

            Text("While recording or transcribing, this shortcut opens the cancel confirmation dialog. Disable it if you want Esc to keep working in other apps.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                ShortcutPresetRow(
                    title: localizedCatalogString("Disabled"),
                    isSelected: selection.isDisabled,
                    action: { onSelect(.disabled) }
                )

                ShortcutPresetRow(
                    title: ShortcutBinding.defaultRecordingCancel.displayName,
                    isSelected: selection == .defaultRecordingCancel,
                    action: { onSelect(.defaultRecordingCancel) }
                )

                ShortcutCaptureRow(
                    savedBinding: savedBinding,
                    isSelected: selection.isCustom && selection != .defaultRecordingCancel,
                    isCapturing: $isCapturing,
                    onSelectSaved: onSelect,
                    onCapture: onSelect
                )
            }

            if let validationMessage, !validationMessage.isEmpty {
                Label(validationMessage, systemImage: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(QuillColor.issueError)
            }
        }
    }
}

private struct ShortcutPresetRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(12)
            .background(isSelected ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityValue(localizedCatalogString(isSelected ? "Selected" : "Not selected"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ShortcutCaptureRow: View {
    let savedBinding: ShortcutBinding?
    let isSelected: Bool
    @Binding var isCapturing: Bool
    let onSelectSaved: (ShortcutBinding) -> Void
    let onCapture: (ShortcutBinding) -> Void

    @State private var captureBackend: LocalShortcutCaptureBackend?
    @State private var captureInputState = ShortcutInputState()
    @State private var currentBinding: ShortcutBinding?

    private var captureHintKey: String? {
        guard isCapturing else { return nil }
        // VoiceOver hears the state too; the visible hint reads the same words.
        return currentBinding == nil
            ? "Recording a shortcut. Press and hold the shortcut you want."
            : "Shortcut entered. Press Esc or Enter to save."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    if let savedBinding {
                        onSelectSaved(savedBinding)
                    } else if !isCapturing {
                        startCapture()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : (savedBinding == nil ? "plus.circle" : "circle"))
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayedBindingName)
                                .font(displayedBindingUsesMonospace ? .system(.body, design: .monospaced).weight(.semibold) : .body)
                                .foregroundStyle(.primary)
                            Text(localizedCatalogString(displayedBindingSubtitle))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }
                    .padding(12)
                    .background(isSelected ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityValue(localizedCatalogString(isSelected ? "Selected" : "Not selected"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .disabled(isCapturing)

                Button(isCapturing ? "Done" : "Record…") {
                    if isCapturing {
                        finishCapture()
                    } else {
                        startCapture()
                    }
                }
                .buttonStyle(.bordered)

                if isCapturing {
                    Button("Cancel") {
                        cancelCapture()
                    }
                    .buttonStyle(.plain)
                }
            }

            if isCapturing {
                Label(
                    localizedCatalogString(currentBinding == nil
                        ? "Press and hold the shortcut you want."
                        : "Press Esc or Enter to save."),
                    systemImage: "keyboard"
                )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .onChange(of: isCapturing) { isCapturing in
            if !isCapturing {
                stopCapture(clearCaptureState: false)
            }
        }
        // The capture hint appears silently, so announce it for VoiceOver.
        .onChange(of: captureHintKey) { key in
            guard let key else { return }
            NSAccessibility.post(
                element: NSApplication.shared,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: localizedCatalogString(key),
                    .priority: NSAccessibilityPriorityLevel.high.rawValue
                ]
            )
        }
        .onDisappear {
            stopCapture(clearCaptureState: true)
        }
    }

    private func startCapture() {
        stopCapture(clearCaptureState: false)
        isCapturing = true
        captureInputState = ShortcutInputState()
        currentBinding = nil

        let backend = LocalShortcutCaptureBackend()
        backend.onInputEvent = { inputEvent in
            let result = ShortcutMatcher.reduce(
                state: captureInputState,
                event: inputEvent,
                configuration: .disabled
            )
            captureInputState = result.state

            guard case .modifierChanged(let keyCode, _) = inputEvent else { return }
            if let binding = ShortcutBinding.fromModifierKeyCode(
                keyCode,
                pressedModifierKeyCodes: captureInputState.pressedModifierKeyCodes,
                allowBareModifier: true
            ) {
                currentBinding = binding
            }
        }
        backend.onKeyDownEvent = { event in
            switch ShortcutCaptureKeyHandling.action(
                for: event,
                pressedModifierKeyCodes: captureInputState.pressedModifierKeyCodes,
                hasPendingCapture: currentBinding != nil
            ) {
            case .finishCapture:
                finishCapture()
            case .updateCapture(let binding):
                currentBinding = binding
            case .ignore:
                return
            }
        }
        backend.start()
        captureBackend = backend
    }

    private func finishCapture() {
        guard let currentBinding else {
            cancelCapture()
            return
        }
        onCapture(currentBinding)
        stopCapture(clearCaptureState: true)
    }

    private func cancelCapture() {
        stopCapture(clearCaptureState: true)
    }

    private func stopCapture(clearCaptureState: Bool) {
        captureBackend?.stop()
        captureBackend = nil
        captureInputState = ShortcutInputState()
        currentBinding = nil
        if clearCaptureState {
            isCapturing = false
        }
    }

    private var displayedBindingName: String {
        if let currentBinding {
            currentBinding.displayName
        } else if let savedBinding {
            savedBinding.displayName
        } else {
            // A recorded shortcut's key names read as they are.
            localizedCatalogString("Custom Shortcut")
        }
    }

    private var displayedBindingSubtitle: String {
        if isCapturing {
            return currentBinding == nil ? "Recording shortcut…" : "Recorded shortcut"
        }
        return savedBinding == nil ? "Record any key combo." : "Saved custom shortcut"
    }

    private var displayedBindingUsesMonospace: Bool {
        currentBinding != nil || savedBinding != nil
    }
}
