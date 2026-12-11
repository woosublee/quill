import AppKit
import SwiftUI
import QuillDesignTokens

@main
struct QuillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @AppStorage("show_menu_bar_icon") private var showMenuBarIcon = true

    var body: some Scene {
        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarView()
                .environmentObject(appDelegate.appState)
        } label: {
            MenuBarLabel()
                .environmentObject(appDelegate.appState)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    NotificationCenter.default.post(name: .showSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

@MainActor
struct MenuBarLabel: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var notificationManager = VocabularyNotificationManager.shared

    private var iconName: String {
        if appState.isRecording { return "record.circle" }
        if appState.isTranscribing { return "ellipsis.circle" }
        return "waveform"
    }

    /// VoiceOver name for the status item; the icon itself stays unchanged.
    private var accessibilityStatusLabel: Text {
        if appState.isRecording { return Text("Quill, recording") }
        if appState.isTranscribing { return Text("Quill, transcribing") }
        if notificationManager.showCheckmark { return Text("Quill, word added to vocabulary") }
        return Text("Quill")
    }

    var body: some View {
        HStack(spacing: 4) {
            if notificationManager.showCheckmark {
                Image(systemName: "checkmark")
            }
            if AppBuild.isDevBundle && !appState.isRecording && !appState.isTranscribing {
                Image(nsImage: StampedMenuBarIcon.templateImage)
                    .renderingMode(.template)
            } else {
                Image(systemName: iconName)
            }
        }
        .animation(QuillCurve.standard.animation, value: notificationManager.showCheckmark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityStatusLabel)
    }
}

enum StampedMenuBarIcon {
    static let templateImage: NSImage = {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath()
            path.windingRule = .evenOdd
            path.append(NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3))
            let bars: [(x: CGFloat, y: CGFloat, h: CGFloat)] = [
                (3.0,  7.0,  2.0),
                (5.5,  5.0,  6.0),
                (8.0,  3.0, 10.0),
                (10.5, 4.0,  8.0),
                (13.0, 6.0,  4.0),
            ]
            for bar in bars {
                path.append(NSBezierPath(
                    roundedRect: NSRect(x: bar.x, y: bar.y, width: 1.5, height: bar.h),
                    xRadius: 0.75, yRadius: 0.75
                ))
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "Quill")
        return image
    }()
}
