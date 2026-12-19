import AppKit
import SwiftUI

extension View {
    /// Opening a sheet should not put a focus ring on its first control, as
    /// in the note window (`AppDelegate.clearInitialFocus`). Tab still moves
    /// keyboard focus there.
    func clearsInitialFocus() -> some View {
        background(InitialFocusClearer().accessibilityHidden(true))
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
            DispatchQueue.main.async { [weak window] in
                window?.makeFirstResponder(nil)
            }
        }
    }
}
