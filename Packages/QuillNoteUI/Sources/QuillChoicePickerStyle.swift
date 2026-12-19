import SwiftUI

extension View {
    /// A picker of a few choices in a row, without the accent color (#992):
    /// the system's glass tabs on macOS 27 and iOS 27, as on a note's
    /// Transcript and Summary. Before them, the system's segmented control.
    public func quillChoicePickerStyle() -> some View {
        modifier(QuillChoicePickerStyle())
    }
}

private struct QuillChoicePickerStyle: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            content
                .pickerStyle(.tabs)
                .buttonBorderShape(.capsule)
                // The system's tabs don't show that they are disabled.
                .opacity(isEnabled ? 1 : 0.5)
        } else {
            content.pickerStyle(.segmented)
        }
        #else
        content.pickerStyle(.segmented)
        #endif
    }
}
