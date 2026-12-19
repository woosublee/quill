#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Opening a sheet or popover on the Mac should not put a focus ring on
    /// its first control (#994). Tab still moves keyboard focus there. Not
    /// for one that opens on a text field to type in. `onExitCommand` needs
    /// focus, so Escape has to come from a `.cancelAction` button instead.
    public func clearsInitialFocus() -> some View {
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
#endif
