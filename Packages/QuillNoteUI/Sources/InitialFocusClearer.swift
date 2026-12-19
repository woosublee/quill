#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Opening a sheet or popover on the Mac should not put a focus ring on
    /// its first control (#994). Tab still moves keyboard focus there. Not
    /// for one that opens on a text field to type in. A sheet without
    /// a Cancel button passes `onEscape`, since `onExitCommand` needs focus.
    public func clearsInitialFocus(onEscape: (() -> Void)? = nil) -> some View {
        background {
            InitialFocusClearer()
                .accessibilityHidden(true)
            if let onEscape {
                Button("", action: onEscape)
                    .keyboardShortcut(.cancelAction)
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct InitialFocusClearer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ClearingView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ClearingView: NSView {
        private var hasCleared = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !hasCleared else { return }
            hasCleared = true
            // SwiftUI picks a first responder after the window appears, so
            // this clears it on the next pass.
            // With keyboard navigation off it picks a text field, whose caret
            // stays.
            DispatchQueue.main.async { [weak window] in
                guard let window, !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(nil)
            }
        }
    }
}
#endif
