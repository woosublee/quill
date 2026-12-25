import AppKit
import SwiftUI
import QuillDesignTokens
import QuillNoteCore

/// The setup window (#1029). Each step asks one thing: a moving picture, a
/// title and a sentence, what the step needs, the dots, one button, and
/// Later where there is something to skip. `SetupFlow` decides the steps,
/// `SetupController` does the work; this draws the frame.
struct SetupView: View {
    @EnvironmentObject private var appState: AppState
    /// Stops itself when the window closes (`stop(whenClosing:)`): this view
    /// may outlive that.
    @ObservedObject var controller: SetupController
    /// Moves VoiceOver to the new step's title after Back or Continue.
    /// Only assistive technologies observe this focus.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isStepTitleFocused: Bool

    var onComplete: @MainActor () -> Void = {}

    /// Tall enough for all of what sync stores to be read above the button
    /// (`shrinksHero`), and still fits a 13-inch MacBook Air.
    static let minSize = NSSize(width: 560, height: 720)

    private var step: SetupFlow.Step { controller.step }

    var body: some View {
        VStack(spacing: 0) {
            // The window's own buttons.
            Color.clear.frame(height: 28)
            ZStack(alignment: .topLeading) {
                stepContent
                    .id(step)
                    // The new step rises into place by itself.
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    // Scrolled content stays under the window's own buttons.
                    .clipped()
                backButton
            }
            bottomBar
        }
        .animation(reduceMotion ? nil : QuillCurve.standard.animation, value: step)
        // The window sets the smallest size (`minSize`): a minimum here would
        // grow by the title bar.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(SetupColor.ink)
        .background(SetupColor.onInk)
        .ignoresSafeArea()
        .cloudConsentSheet($controller.cloudConsentRequest, appState: appState)
        .sheet(item: calendarSheetProvider, onDismiss: controller.calendarSheetDidClose) { provider in
            CalendarSelectionSheet(provider: provider, googleAccountKey: appState.calendarSelectionSheetGoogleAccountKey)
                .environmentObject(appState)
        }
        .modifier(SetupSyncAlerts(model: controller.sync))
        .onAppear {
            #if QUILL_DESIGN_SHOTS
            if DesignSceneFixture.active != nil { return }
            #endif
            controller.start()
        }
        .onDisappear { controller.stop() }
        .onChange(of: step) { _ in focusStepTitleForVoiceOver() }
        .onChange(of: controller.microphone == .granted) { granted in
            announcePermissionGranted(granted, at: .microphone, "Microphone access granted")
        }
        .onChange(of: controller.accessibilityGranted) { granted in
            announcePermissionGranted(granted, at: .paste, "Accessibility access granted")
        }
        .onChange(of: appState.hasSpeechRecognitionPermission) { granted in
            announcePermissionGranted(granted, at: .microphone, "Speech Recognition access granted")
        }
        .onChange(of: appState.hasScreenRecordingPermission) { granted in
            announcePermissionGranted(granted, at: .macAudio, "Screen & System Audio Recording access granted")
        }
        .onChange(of: controller.notificationsAllowed) { granted in
            announcePermissionGranted(granted, at: .reminders, "Notifications allowed")
        }
        .onChange(of: controller.isCapturingShortcut) { isCapturing in
            if isCapturing {
                appState.suspendHotkeyMonitoringForShortcutCapture()
            } else {
                appState.resumeHotkeyMonitoringAfterShortcutCapture()
            }
        }
        .onChange(of: controller.isSyncOn && !controller.situation.isTurningOnSync) { isOn in
            if isOn { controller.syncDidTurnOn() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.appDidBecomeActive()
        }
    }

    /// The calendars to choose from, asked for by the calendar step; one
    /// Settings opens stays there.
    private var calendarSheetProvider: Binding<CalendarProvider?> {
        Binding(
            get: { step == .calendar ? appState.calendarSelectionSheetProvider : nil },
            set: { appState.calendarSelectionSheetProvider = $0 }
        )
    }

    // MARK: Steps

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            page(306, title: "Speak, and it becomes a note",
                 detail: "Record, and Quill turns it into text for your notes.") {
                SetupRecordHero(label: localizedCatalogString("Press to record"))
            } below: { EmptyView() }
        case .transcribe:
            page(76, title: "Choose how to transcribe", detail: "You can change this later in Settings.") {
                SetupSpeechToText()
            } below: {
                SetupTranscriptionChoices(controller: controller)
            }
        case .apiKey:
            page(196, title: "Enter your API key", detail: "You can choose a service other than Groq later in Settings.") {
                SetupSpeechToText()
            } below: {
                SetupAPIKeyField(controller: controller)
            }
        case .download:
            page(196, title: "You can go on while it downloads", detail: downloadDetail) {
                SetupSpeechToText()
            } below: {
                SetupDownloadCard(controller: controller)
            }
        case .microphone:
            page(226, title: "Quill needs the microphone to record", detail: "You can change this later in System Settings.") {
                SetupMicrophone()
            } below: {
                SetupMicrophonePermissions(controller: controller)
            }
        case .macAudio:
            page(306, title: macAudioTitle, detail: macAudioDetail) { SetupMeeting() } below: {
                if controller.system.hasScreenRecording() {
                    allowed
                } else if controller.recordOnlyAudioSource == .systemAudio, controller.processingLocation == .recordOnly {
                    note("Microphone access is not needed for System Audio. Quill will ask when you start a recording that uses the microphone.")
                }
            }
        case .paste:
            page(286, title: "Paste what you say right away?",
                 detail: controller.accessibilityGranted
                     ? "The text goes in at the cursor of the app you're using."
                     : "The text goes in at the cursor of the app you're using. Turn on Quill in System Settings › Accessibility.") {
                SetupPasteIntoMail()
            } below: {
                if controller.accessibilityGranted { allowed }
            }
        case .calendar:
            page(296, title: "Connect your calendar?",
                 detail: "Quill finds events that overlap your recordings to suggest note titles and add attendees to summaries. With sync on, events attached to notes are shared with your other devices too.") {
                SetupCalendarNote()
            } below: { calendarState }
        case .reminders:
            page(296, title: "Get a reminder before meetings?", detail: "Quill reminds you to record before a meeting starts.") {
                SetupMeetingReminder()
            } below: {
                if controller.areRemindersOn {
                    allowed
                } else if controller.notificationStatus == .denied {
                    note("Notifications are disabled in System Settings.")
                }
            }
        case .sync:
            // Turning on is the consent to what is stored, so all of it shows
            // before the button: the picture makes room where the text is long.
            page(228, shrinksHero: true, title: "Where should notes sync?",
                 detail: "When it's on, your notes and recordings stay the same on your other devices.") {
                SetupSyncDevices()
            } below: {
                if controller.isSyncOn {
                    SetupAllowedLabel(title: NoteSyncDestinationPreference.current() == .googleDrive ? "Google Drive" : "iCloud")
                        .frame(maxWidth: .infinity)
                } else if let sync = controller.sync {
                    SetupSyncPlaces(model: sync)
                }
            }
        case .shortcut:
            page(336, title: "Choose your recording keys", detail: "You can use both, and change them later in Settings.") {
                SetupShortcutCards(controller: controller)
            } below: {
                SetupShortcutNotes(controller: controller)
            }
        case .ready:
            page(246, title: "You're ready", detail: "Press the red button to start your first recording. In other apps, use the shortcut.") {
                SetupRecordHero(label: localizedCatalogString("Now press it"))
            } below: {
                SetupSummary(controller: controller)
            }
        }
    }

    /// The picture, the title, and the step's content, from the top. Scrolls
    /// when it doesn't fit, after trying a smaller picture, then none, with
    /// `shrinksHero`.
    private func page<Hero: View, Below: View>(
        _ heroHeight: CGFloat, shrinksHero: Bool = false, title: LocalizedStringKey, detail: LocalizedStringKey,
        @ViewBuilder hero: () -> Hero, @ViewBuilder below: () -> Below
    ) -> some View {
        let hero = hero()
        let below = below()
        let column = { (scale: CGFloat) in
            VStack(spacing: 0) {
                if scale > 0 {
                    hero
                        .scaleEffect(scale)
                        .frame(height: heroHeight * scale)
                        .frame(maxWidth: .infinity)
                        .padding(.top, QuillSpacing.space16)
                        .setupRise()
                }
                stepHeader(title: title, detail: detail)
                    .padding(.top, 20)
                    .setupRise(delay: 0.12)
                VStack(spacing: 8) {
                    if controller.permissionsChangedBeforeCompletion {
                        SetupNotice(text: Text("Permissions changed. Allow the required access to finish setup."))
                    }
                    below
                }
                .frame(width: 440)
                .padding(.top, 22)
                .setupRise(delay: 0.24)
                Color.clear.frame(height: 12).id("end")
            }
            .frame(maxWidth: .infinity)
        }
        return ScrollViewReader { scroll in
            Group {
                if shrinksHero {
                    ViewThatFits(in: .vertical) {
                        column(1)
                        column(0.9)
                        column(0.8)
                        column(0.7)
                        column(0.55)
                        column(0)
                        ScrollView { column(0) }
                    }
                } else {
                    ScrollView { column(1) }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .onAppear { showAudioSource(with: scroll) }
            .onChange(of: controller.processingLocation) { _ in showAudioSource(with: scroll) }
        }
    }

    /// What to record opens under the list's last row, below the window's
    /// edge at its first size. Scrolled once it has its place.
    private func showAudioSource(with scroll: ScrollViewProxy) {
        guard step == .transcribe, controller.processingLocation == .recordOnly else { return }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : QuillCurve.standard.animation) { scroll.scrollTo("end", anchor: .bottom) }
        }
    }

    private func stepHeader(title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(spacing: 11) {
            Text(title)
                .font(.system(size: 28, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isStepTitleFocused)
            Text(detail)
                .font(.system(size: 15))
                .lineSpacing(4)
                .foregroundStyle(SetupColor.detail)
                .frame(maxWidth: 440)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, QuillSpacing.space40)
    }

    private var allowed: some View {
        SetupAllowedLabel().frame(maxWidth: .infinity)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(SetupColor.detail)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private var downloadDetail: LocalizedStringKey {
        "Quill transcribes with Apple Speech until then, and switches to \(SetupText.name(of: controller.localModel)) when it's done."
    }

    /// Recording system audio alone or with the microphone was chosen, so
    /// this isn't a question any more.
    private var isMacAudioRequired: Bool {
        controller.situation.requiredPermissions.contains(.screenRecording)
    }

    private var macAudioTitle: LocalizedStringKey {
        isMacAudioRequired ? "Quill needs permission to record this Mac's sound" : "Record the other side's voice too?"
    }

    private var macAudioDetail: LocalizedStringKey {
        // Once allowed, there is nothing left to turn on in System Settings.
        if controller.system.hasScreenRecording() {
            return "Quill also records the sound your Mac plays, like a video call."
        }
        return isMacAudioRequired
            ? "When you turn on Quill in System Settings, the app reopens and continues from this step."
            : "Quill also records the sound your Mac plays, like a video call. When you turn on Quill in System Settings, the app reopens and continues from this step."
    }

    @ViewBuilder
    private var calendarState: some View {
        // Google Calendar, connected in Settings, answers the step too.
        if controller.isCalendarConnected {
            SetupAllowedLabel(title: "Connected").frame(maxWidth: .infinity)
        } else {
            appleCalendarState
        }
    }

    @ViewBuilder
    private var appleCalendarState: some View {
        switch controller.system.calendar() {
        case .notConnected:
            EmptyView()
        case .needsAccess:
            note("Ask again, or turn on Quill in System Settings › Privacy & Security › Calendars.")
        case .connected(needsSelection: true):
            note("Choose at least one calendar to use.")
        case .connected(needsSelection: false):
            EmptyView()
        }
    }

    // MARK: Frame

    @ViewBuilder
    private var backButton: some View {
        if step != .welcome {
            // A sign-in can be left; sync turning on is waited for.
            Button { controller.goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SetupColor.detail)
                    .frame(width: 32, height: 32)
                    .background(SetupColor.onInk.opacity(0.9), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(controller.isValidatingKey || controller.situation.isTurningOnSync)
            .accessibilityLabel(Text("Back"))
            .padding(.leading, QuillSpacing.space16)
            .padding(.top, QuillSpacing.space16)
        }
    }

    private var bottomBar: some View {
        let primary = primaryAction
        return VStack(spacing: 0) {
            stepIndicator.padding(.bottom, 16)
            Button(action: primary.perform) {
                HStack(spacing: 8) {
                    if primary.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Text(primary.title)
                }
            }
            .buttonStyle(SetupPillButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(primary.isDisabled)
            // Kept without a second button too, so the first doesn't move.
            ZStack {
                Color.clear
                if let secondary = secondaryAction {
                    Button(secondary.title, action: secondary.perform)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(SetupColor.detail)
                        .buttonStyle(SetupQuietButtonStyle())
                        .disabled(secondary.isDisabled)
                }
            }
            .frame(height: 44)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    private struct Action {
        let title: LocalizedStringKey
        var isBusy = false
        var isDisabled = false
        let perform: () -> Void
    }

    private var continueAction: Action {
        Action(title: "Continue", isDisabled: !SetupFlow.canContinue(from: step, in: controller.situation)) {
            controller.goForward()
        }
    }

    private var primaryAction: Action {
        switch step {
        case .welcome:
            return Action(title: "Get Started") { controller.goForward() }
        case .transcribe:
            return Action(title: "Continue", isDisabled: !SetupFlow.canContinue(from: step, in: controller.situation)) {
                controller.confirmTranscription()
            }
        case .apiKey:
            return Action(
                title: controller.isValidatingKey ? "Validating..." : "Continue",
                isBusy: controller.isValidatingKey,
                isDisabled: controller.isValidatingKey || (controller.trimmedAPIKey.isEmpty && !controller.isAPIKeyUnchanged)
            ) { controller.confirmAPIKey() }
        case .download, .microphone, .shortcut:
            return continueAction
        case .macAudio:
            if controller.system.hasScreenRecording() { return continueAction }
            return Action(title: "Open Settings") { controller.requestScreenRecording() }
        case .paste:
            // The button is the yes to pasting, which starts off.
            if controller.isPasteReady { return continueAction }
            return Action(title: controller.accessibilityGranted ? "Turn On" : "Open Settings") { controller.requestPaste() }
        case .calendar:
            if controller.isCalendarConnected { return continueAction }
            switch controller.system.calendar() {
            case .notConnected:
                return Action(title: "Allow") { controller.connectCalendar() }
            case .needsAccess:
                return Action(title: "Ask Again", isDisabled: appState.isAskingForAppleCalendarAccess) {
                    controller.connectCalendar()
                }
            case .connected(needsSelection: true):
                return Action(title: "Choose Calendars…") { controller.connectCalendar() }
            case .connected(needsSelection: false):
                return continueAction
            }
        case .reminders:
            if controller.areRemindersOn { return continueAction }
            return Action(title: controller.notificationStatus == .denied ? "Open Settings" : "Allow Notifications") {
                controller.turnOnReminders()
            }
        case .sync:
            guard let sync = controller.sync, !controller.isSyncOn else { return continueAction }
            return Action(
                title: sync.chosenPlace == .googleDrive ? "Sign in with Google and Turn On" : "Turn On iCloud Sync",
                isBusy: sync.isSigningIn || controller.situation.isTurningOnSync,
                isDisabled: !sync.canTurnOn
            ) { controller.turnOnSync() }
        case .ready:
            return Action(title: "Get Started") {
                if controller.finish() { onComplete() }
            }
        }
    }

    private var secondaryAction: Action? {
        let situation = controller.situation
        switch step {
        case .apiKey:
            return Action(title: "Choose Another Way", isDisabled: controller.isValidatingKey) { controller.chooseAnotherWay() }
        case .microphone:
            guard SetupFlow.canContinueWithoutPermission(in: situation) else { return nil }
            return Action(title: "Continue Without Permission") { controller.continueWithoutPermission() }
        case .macAudio where controller.system.hasScreenRecording(),
             .paste where controller.isPasteReady,
             .calendar where controller.isCalendarConnected,
             .reminders where controller.areRemindersOn,
             .sync where controller.isSyncOn:
            return nil
        default:
            guard SetupFlow.canSkip(step, in: situation) else { return nil }
            // Turning on is waited for; a Google sign-in can be left.
            return Action(title: "Later", isDisabled: situation.isTurningOnSync) { controller.skip() }
        }
    }

    /// The step on screen is a long dot.
    private var stepIndicator: some View {
        let dots = SetupFlow.dots(at: step, in: controller.situation)
        return HStack(spacing: 6) {
            ForEach(0..<dots.count, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(index == dots.index ? 1 : 0.2))
                    .frame(width: index == dots.index ? 18 : 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(localizedCatalogFormat("Step %d of %d", dots.index + 1, dots.count)))
    }

    // MARK: Assistive technologies

    /// Moves VoiceOver to the new step's heading once the step has appeared.
    /// Does nothing unless VoiceOver is running.
    private func focusStepTitleForVoiceOver() {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        isStepTitleFocused = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            isStepTitleFocused = true
        }
    }

    /// Announces a permission that became granted while its step is showing.
    /// Assistive technologies only; nothing changes on screen.
    private func announcePermissionGranted(_ granted: Bool, at permissionStep: SetupFlow.Step, _ messageKey: String) {
        // The permission guide announces grants it is waiting for itself.
        guard granted, step == permissionStep, !appState.isPermissionGuidePresented else { return }
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: localizedCatalogString(messageKey),
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}

private struct SetupSyncAlerts: ViewModifier {
    let model: SyncTurnOnModel?

    func body(content: Content) -> some View {
        if let model {
            content.syncTurnOnAlerts(model)
        } else {
            content
        }
    }
}
