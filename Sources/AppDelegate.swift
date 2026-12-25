import Combine
import SwiftUI
import UserNotifications

class AppDelegate: NSObject, NSApplicationDelegate {
    #if QUILL_DESIGN_SHOTS
    let appState = AppState(dependencies: DesignSceneFixture.makeAppStateDependencies())
    #else
    let appState = AppState()
    #endif
    var setupWindow: NSWindow?
    /// Whether `setupWindow` is still open: on screen, minimized, or hidden
    /// with the app (`isVisible` is false for the last two). Cleared when it
    /// closes (#882).
    private var isSetupWindowOpen = false
    private var setupWindowCloseObserver: NSObjectProtocol?
    private var settingsWindow: NSWindow?
    private var noteBrowserWindow: NSWindow?
    private var mcpServer: MCPServer?
    private var mcpServerSettingObserver: AnyCancellable?
    private var newSettingsWindow: NSWindow?
    private var newSettingsModel: ConnectionsChoicesModel?
    private var shouldRestoreAfterSetupWindowClose = false
    /// False while setup, first or run again, still holds them back.
    private var didStartPostSetupServices = false

    private func patchSettingsMenuItem() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
        if let item = appMenu.items.first(where: {
            Self.isSettingsMenuItemTitle($0.title, localizedSettingsTitle: String(localized: "Settings..."))
        }) {
            item.keyEquivalent = ","
            item.keyEquivalentModifierMask = .command
            item.target = self
            item.action = #selector(handleShowSettings)
        } else {
            let item = NSMenuItem(
                title: NSLocalizedString("Settings...", comment: "Settings menu action"),
                action: #selector(handleShowSettings),
                keyEquivalent: ","
            )
            item.keyEquivalentModifierMask = .command
            item.target = self
            let insertIndex = min(2, appMenu.items.count)
            appMenu.insertItem(NSMenuItem.separator(), at: insertIndex)
            appMenu.insertItem(item, at: insertIndex + 1)
        }
    }

    static func isSettingsMenuItemTitle(_ title: String, localizedSettingsTitle: String) -> Bool {
        let recognizedTitles = [localizedSettingsTitle, "Settings...", "Settings", "Preferences...", "Preferences"]
        return recognizedTitles.contains(title)
    }

    /// Quill always keeps its Dock icon: the Dock icon opens the note
    /// browser. Info.plist launches it as a regular app (no LSUIElement,
    /// #881), so the Dock icon bounces while it starts; this only
    /// re-asserts that launch policy.
    func updateActivationPolicy() {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if QUILL_DESIGN_SHOTS
        if let scene = DesignSceneFixture.active {
            launchDesignScene(scene)
            return
        }
        #endif
        NetworkMonitor.shared.start()

        AppNotificationManager.shared.install()
        AppNotificationManager.shared.setCalendarReminderHandler { [weak self] action in
            self?.appState.startRecordingFromCalendarReminder(action)
        }

        // 저장된 appearance 설정 적용
        let savedAppearance = UserDefaults.standard.string(forKey: "app_appearance") ?? "system"
        switch savedAppearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":  NSApp.appearance = NSAppearance(named: .darkAqua)
        default:      NSApp.appearance = nil
        }

        // SwiftUI 메뉴 초기화 이후 Settings 단축키 강제 설정
        DispatchQueue.main.async {
            self.patchSettingsMenuItem()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowSetup),
            name: .showSetup,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowSettings),
            name: .showSettings,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowNoteBrowser),
            name: .showNoteBrowser,
            object: nil
        )

        appState.startLocalAIIdleShutdownMonitoring()
        // Sync first, so the first purge knows sync runs and asks iCloud
        // before deleting (#562).
        appState.startNoteSync()
        appState.startRecentlyDeletedPurgeSchedule()

        if !appState.hasCompletedSetup {
            showSetupWindow()
        } else {
            startPostSetupServices()
            showNewSettingsIfNeeded()
        }

    }

    #if QUILL_DESIGN_SHOTS
    /// Design screenshots only (`DesignSceneFixture`): the note window on
    /// the scene's synthetic notes, with no other service started.
    private func launchDesignScene(_ scene: DesignSceneFixture.Scene) {
        NSApp.appearance = NSAppearance(named: .aqua)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowNoteBrowser),
            name: .showNoteBrowser,
            object: nil
        )
        if scene == .setup {
            showSetupSceneWindow()
            return
        }
        updateActivationPolicy()
        showNoteBrowserWindow()
        if let window = noteBrowserWindow {
            window.setContentSize(NSSize(width: 1100, height: 720))
            window.center()
        }
        MainActor.assumeIsolated { DesignSceneFixture.present(scene, in: appState) }
    }

    /// One setup step (`-QuillDesignSetupStep`), never in front, and off
    /// screen when it is only drawn into a file.
    private func showSetupSceneWindow() {
        MainActor.assumeIsolated {
            NSApp.appearance = DesignSceneFixture.setupAppearance
            let window = makeSetupWindow(DesignSceneFixture.setupView(in: appState).environmentObject(appState))
            if DesignSceneFixture.usesMinimumSize { window.setFrame(NSRect(origin: .zero, size: SetupView.minSize), display: false) }
            window.orderBack(nil)
            if DesignSceneFixture.isSnapshot {
                window.setFrameOrigin(NSPoint(x: -8000, y: -8000))
            }
            setupWindow = window
            DesignSceneFixture.saveSnapshotsIfAsked()
        }
    }
    #endif

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let recordingReply = appState.requestTerminationWhileRecording()
        guard recordingReply == .terminateNow else { return recordingReply }
        return appState.requestTerminationAfterModelCleanup()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Quitting with New settings open keeps the AI tools choice; the
        // window comes back next time, since it may not have been read.
        // Only the setting is saved; no server starts while quitting.
        if let selection = newSettingsModel?.selection, selection.wantsMCP != selection.mcpWasOn {
            UserDefaults.standard.set(selection.wantsMCP, forKey: AppState.mcpServerEnabledStorageKey)
        }
        // Quitting ends the Cancel window of a just-deleted summary.
        appState.finalizePendingSummaryDeletion()
        appState.stopRecentlyDeletedPurgeSchedule()
        // Pieces of a deleted unrecovered recording are removed in the
        // background; let that finish so the note does not come back.
        appState.waitForPendingRecordingPieceRemovals(timeout: 2)
        appState.speakerLabels.stopAll()
        #if QUILL_DESIGN_SHOTS
        // Last, after the work above that still writes to the scene's store.
        DesignSceneFixture.removeTemporaryFiles()
        #endif
    }

    /// iCloud sync registers for CloudKit pushes; without them another Mac's
    /// changes mostly wait until Quill comes to the front. Only the error's
    /// domain and code are printed.
    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let nsError = error as NSError
        print("[NoteSync] Push registration failed: \(nsError.domain) \(nsError.code)")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard appState.hasCompletedSetup else {
            // Setup isn't finished (#882): bring its window back, or reopen it
            // if it was closed. Handled here, so AppKit doesn't also restore
            // another minimized window over it.
            if !frontOpenSetupWindow() { showSetupWindow() }
            return false
        }
        // 독 클릭 = 항상 노트 브라우저 앞으로
        showNoteBrowserWindow()
        return true
    }

    @MainActor
    @objc func handleShowSetup() {
        // Setup asks about sync too, so the New settings window just closes;
        // its choices aren't applied over the wizard.
        newSettingsModel = nil
        newSettingsWindow?.close()
        // Single wizard at a time — opening a second leaks the first's
        // willClose observer and breaks the bail-restore.
        if frontOpenSetupWindow() { return }

        if let setupWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: setupWindow)
        }
        shouldRestoreAfterSetupWindowClose = false

        let wasCompleted = appState.hasCompletedSetup
        appState.hasCompletedSetup = false
        appState.stopAccessibilityPolling()
        appState.stopHotkeyMonitoring()
        showSetupWindow(isRerun: wasCompleted)
    }

    @MainActor
    @objc private func handleSetupWindowDidClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.willCloseNotification,
            object: notification.object
        )
        let shouldRestore = shouldRestoreAfterSetupWindowClose
        shouldRestoreAfterSetupWindowClose = false
        // A re-run closed early ends here; its choices aren't resumed later.
        SetupFlow.clearSavedProgress(in: .standard)
        UserDefaults.standard.removeObject(forKey: SetupFlow.rerunKey)
        if shouldRestore, !appState.hasCompletedSetup {
            appState.hasCompletedSetup = true
            if didStartPostSetupServices {
                appState.startHotkeyMonitoring()
                appState.startAccessibilityPolling()
            } else {
                // Quill was quit during the re-run, so this launch opened it
                // again instead of starting them.
                startPostSetupServices()
            }
        }
        setupWindow = nil
        updateActivationPolicy()
    }

    @objc private func handleShowSettings() {
        showSettingsWindow()
    }

    @objc private func handleShowNoteBrowser() {
        showNoteBrowserWindow()
    }


private func showNoteBrowserWindow() {
        NSApp.setActivationPolicy(.regular)
        MainActor.assumeIsolated { appState.noteSyncController?.fetchSoon() }

        if let noteBrowserWindow, noteBrowserWindow.isVisible {
            noteBrowserWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        if noteBrowserWindow == nil {
            presentNoteBrowserWindow()
        } else if let noteBrowserWindow {
            noteBrowserWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Opening a new window should not put a focus ring on its first control.
    /// Not for one brought back from the Dock, which keeps its caret.
    /// Keyboard focus still moves there with Tab. SwiftUI picks a first
    /// responder after the window appears, so this clears it on the next pass.
    private func clearInitialFocus(in window: NSWindow) {
        DispatchQueue.main.async { [weak window] in
            window?.makeFirstResponder(nil)
        }
    }

    private func presentNoteBrowserWindow() {
        let view = NoteBrowserView()
            .environmentObject(appState)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // Unified title bar: the traffic lights sit on the sidebar's first row.
        // The title stays set for Mission Control and the Window menu.
        window.title = AppName.displayName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // An empty unified toolbar gives the taller title bar, so the traffic
        // lights get the standard inset from the top and left edges.
        window.toolbar = NSToolbar(identifier: "NoteBrowser")
        window.toolbarStyle = .unified
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 600, height: 400)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        clearInitialFocus(in: window)

        noteBrowserWindow = window

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.noteBrowserWindow = nil
        }
    }

    private func showSettingsWindow() {
        NSApp.setActivationPolicy(.regular)

        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        if settingsWindow == nil {
            presentSettingsWindow()
        } else {
            settingsWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func presentSettingsWindow() {
        let settingsView = SettingsView()
            .environmentObject(appState)
        let hostingView = NSHostingView(rootView: settingsView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // Same unified title bar as the Note Browser: no title text or
        // separator, traffic lights on the sidebar's first row. The title
        // stays set for Mission Control and the Window menu.
        window.title = AppName.displayName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbar = NSToolbar(identifier: "Settings")
        window.toolbarStyle = .unified
        window.contentView = hostingView
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        clearInitialFocus(in: window)

        settingsWindow = window

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.settingsWindow = nil
        }
    }


    /// The window of one setup, or of one of its steps for a screenshot.
    @MainActor
    private func makeSetupWindow(_ view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppName.displayName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        let hostingView = NSHostingView(rootView: view)
        // Only `minSize` limits the window, not what a step would like.
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.minSize = SetupView.minSize
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    @MainActor
    func showSetupWindow(isRerun: Bool = false) {
        NSApp.setActivationPolicy(.regular)

        // A re-run that Quill was quit in the middle of is still one.
        let isRerun = isRerun || UserDefaults.standard.bool(forKey: SetupFlow.rerunKey)
        let controller = SetupController(appState: appState, isRerun: isRerun)
        let setupView = SetupView(controller: controller, onComplete: { [weak self] in
            self?.completeSetup()
        })
        .environmentObject(appState)

        let window = makeSetupWindow(setupView)
        // Nothing that finishes after it closes may save or apply. The
        // controller listens itself, whatever the observers below do first.
        controller.stop(whenClosing: window)
        window.makeKeyAndOrderFront(nil)

        clearInitialFocus(in: window)

        self.setupWindow = window
        isSetupWindowOpen = true
        if let setupWindowCloseObserver {
            NotificationCenter.default.removeObserver(setupWindowCloseObserver)
        }
        setupWindowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            guard let self, let window, self.setupWindow === window else { return }
            self.isSetupWindowOpen = false
        }
        // Restore prior state if the user closes the wizard without completing.
        // completeSetup() flips hasCompletedSetup back to true before window.close(),
        // so the !hasCompletedSetup check there correctly skips the restore.
        if isRerun {
            shouldRestoreAfterSetupWindowClose = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleSetupWindowDidClose),
                name: NSWindow.willCloseNotification,
                object: window
            )
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Brings back a setup wizard that is still open (on screen, minimized,
    /// or hidden with the app) and says whether there was one. Only a closed
    /// wizard is opened again: a second one would break a re-run's close
    /// observer and its bail-restore (#882).
    @MainActor
    private func frontOpenSetupWindow() -> Bool {
        guard let setupWindow, isSetupWindowOpen else { return false }
        if setupWindow.isMiniaturized { setupWindow.deminiaturize(nil) }
        setupWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    @MainActor
    func completeSetup() {
        appState.hasCompletedSetup = true
        // Setup asked about sync itself, and AI tools stay in Settings: the
        // one-time New settings window is only for people who updated.
        UserDefaults.standard.set(true, forKey: ConnectionsChoices.seenStorageKey)
        setupWindow?.close()
        setupWindow = nil
        startPostSetupServices()
    }

    /// Existing users get the new iCloud sync and AI tools switches once,
    /// in a small window of their own; nothing else about setup changes.
    /// Done and the close button both apply what is chosen.
    @MainActor
    private func showNewSettingsIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: ConnectionsChoices.seenStorageKey),
              newSettingsWindow == nil, setupWindow == nil else { return }
        let hadMCPOff = !appState.isMCPServerEnabled
        let model = ConnectionsChoicesModel(
            selection: ConnectionsChoices.Selection(
                wantsMCP: appState.isMCPServerEnabled,
                mcpWasOn: appState.isMCPServerEnabled
            )
        )
        newSettingsModel = model
        let view = NewSettingsView(model: model, showsMCPChangeNote: hadMCPOff, onDone: { [weak self] in
            self?.newSettingsWindow?.close()
        })
        .environmentObject(appState)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 640),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppName.displayName
        window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: view)
        window.minSize = NSSize(width: 560, height: 520)
        window.isReleasedWhenClosed = false
        window.center()
        newSettingsWindow = window
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleNewSettingsWindowWillClose),
            name: NSWindow.willCloseNotification,
            object: window
        )
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        clearInitialFocus(in: window)
    }

    /// Done and the close button both end here and apply the choices.
    @MainActor
    @objc private func handleNewSettingsWindowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.willCloseNotification,
            object: notification.object
        )
        let selection = newSettingsModel?.selection
        newSettingsWindow = nil
        newSettingsModel = nil
        // No model means setup was re-run over the window: apply nothing.
        if let selection {
            applyConnectionsChoices(selection)
        }
    }

    /// Applies the Connections and Sync choices together and marks them
    /// seen. Turning on iCloud sync can fail (signed out, offline); that is
    /// said right away, since the choice isn't offered again.
    @MainActor
    private func applyConnectionsChoices(_ selection: ConnectionsChoices.Selection) {
        UserDefaults.standard.set(true, forKey: ConnectionsChoices.seenStorageKey)
        applyMCPChoice(selection)
        guard selection.wantsICloudSync,
              let controller = appState.noteSyncController,
              !controller.isEnabled else { return }
        // New settings offers iCloud; Google Drive is chosen in Settings,
        // with its sign-in. Moving here from Google Drive is held back as Settings
        // holds it: audio still to delete there, or recordings only there
        // (or not countable), stay for Settings to sort out.
        func canMoveToICloud() -> Bool {
            guard NoteSyncDestinationPreference.current() != .iCloud else { return true }
            let audioLeft = controller.audioLeftInICloud && !controller.audioLeftOnlyInOtherAccounts
            return !audioLeft && controller.recordingsOnlyInICloud?.isEmpty == true
        }
        // The place is set as sync starts: Settings may be turning on
        // Google Drive meanwhile, and then it stays.
        func turnOnICloud() async -> NoteSyncTurnOnFailure? {
            // Checked and read at each try: Settings may change it between two.
            guard canMoveToICloud() else {
                print("[NoteSync] New settings left sync off: recordings are only in Google Drive")
                return nil
            }
            var previous = NoteSyncDestinationPreference.current()
            let outcome = await controller.turnOn(
                prepare: {
                    previous = NoteSyncDestinationPreference.current()
                    NoteSyncDestinationPreference.set(.iCloud)
                },
                undo: { NoteSyncDestinationPreference.set(previous) }
            )
            if case .failed(let failure) = outcome { return failure }
            return nil
        }
        Task { @MainActor [weak self] in
            // Right after launch the note store may still be loading.
            var failure = await turnOnICloud()
            var attempts = 0
            while failure == .notReady, attempts < 10, !controller.isEnabled {
                attempts += 1
                try? await Task.sleep(for: .seconds(1))
                failure = await turnOnICloud()
            }
            // Sync may have been turned on in Settings meanwhile.
            if let failure, !controller.isEnabled {
                self?.showICloudSyncTurnOnFailure(failure)
            }
        }
    }

    /// Only a change is applied, so a switch flipped in Settings meanwhile stays.
    @MainActor
    private func applyMCPChoice(_ selection: ConnectionsChoices.Selection) {
        if selection.wantsMCP != selection.mcpWasOn {
            appState.isMCPServerEnabled = selection.wantsMCP
        }
    }

    @MainActor
    private func showICloudSyncTurnOnFailure(_ failure: NoteSyncTurnOnFailure) {
        let reason: String
        switch failure {
        case .signedOut:
            reason = localizedCatalogString("Check your iCloud account in System Settings, then try again.")
        case .notReady:
            reason = localizedCatalogString("Notes can't sync right now. If history recovery is running, try again after it finishes.")
        case .unreachable:
            reason = localizedCatalogString("Check your internet connection and try again. Sync is still off.")
        }
        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Couldn't turn on iCloud sync")
        alert.informativeText = reason + "\n\n" + localizedCatalogString("You can turn it on later in Settings › Sync.")
        alert.addButton(withTitle: localizedCatalogString("Open Settings"))
        alert.addButton(withTitle: localizedCatalogString("OK"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            appState.selectedSettingsTab = .sync
            showSettingsWindow()
        }
    }

    /// Every service a normal relaunch starts once setup is already
    /// complete. Finishing the setup wizard must start the same set, so
    /// this is the single shared entry point for both.
    @MainActor
    private func startPostSetupServices() {
        didStartPostSetupServices = true
        updateActivationPolicy()
        // 앱 시작과 함께 노트 브라우저 자동 오픈
        showNoteBrowserWindow()
        appState.startHotkeyMonitoring()
        appState.startAccessibilityPolling()
        Task { @MainActor in
            UpdateManager.shared.startPeriodicChecks()
        }

        if appState.requiresAccessibility, !AXIsProcessTrusted() {
            appState.promptForAccessibilityAccess()
        }

        observeMCPServerSetting()
        appState.startCalendarRecordingReminderScheduling()
        appState.startGoogleCalendarHealthCheck()
    }

    private func startMCPServer() {
        guard mcpServer == nil else { return }
        let server = MCPServer(appState: appState)
        appState.onTranscriptionCompleted = { [weak server] transcript, context in
            server?.notifyRecordingCompleted(transcript: transcript, context: context)
        }
        server.onStatusChange = { [weak self, weak server] status in
            DispatchQueue.main.async {
                // A server already stopped doesn't report any more.
                guard let self, let server, self.mcpServer === server else { return }
                if status == .failed {
                    // Let go of the dead listener, so turning the switch off
                    // and on starts a fresh one.
                    self.stopMCPServer(status: .failed)
                } else {
                    self.appState.mcpServerStatus = status
                }
            }
        }
        appState.mcpServerStatus = .starting
        do {
            try server.start()
            mcpServer = server
        } catch {
            print("[MCP] Failed to start server: \(error)")
            appState.onTranscriptionCompleted = nil
            appState.mcpServerStatus = .failed
        }
    }

    /// Closes the MCP port (`MCPServer.port`) and drops connected AI tools.
    private func stopMCPServer(status: MCPServerStatus = .off) {
        appState.onTranscriptionCompleted = nil
        // Context a tool added isn't kept for the next tool to read.
        appState.mcpAdditionalContext = ""
        appState.mcpLastRecordingFailed = false
        mcpServer?.stop()
        mcpServer = nil
        appState.mcpServerStatus = status
    }

    /// Settings › AI Tools turns the server on and off; it starts off.
    private func observeMCPServerSetting() {
        guard mcpServerSettingObserver == nil else { return }
        mcpServerSettingObserver = appState.$isMCPServerEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                if isEnabled {
                    self?.startMCPServer()
                } else {
                    self?.stopMCPServer()
                }
            }
    }
}
