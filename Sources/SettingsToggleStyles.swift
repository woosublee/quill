import QuillDesignTokens
import SwiftUI

/// An on/off row in a Settings card (#994): the label, then the switch at the
/// card's trailing edge. `SettingsCard` says which of the two a row uses.
struct SettingsRowToggleStyle: ToggleStyle {
    let controlSize: ControlSize

    func makeBody(configuration: Configuration) -> some View {
        SettingsRowToggle(configuration: configuration, controlSize: controlSize)
    }
}

extension ToggleStyle where Self == SettingsRowToggleStyle {
    /// Turns on or off the whole feature a card is about.
    static var settingsFeature: SettingsRowToggleStyle { .init(controlSize: .regular) }
    /// One option inside a card.
    static var settingsOption: SettingsRowToggleStyle { .init(controlSize: .small) }
}

/// One of several things chosen from a list: calendars, or what Save Files
/// saves (#994). It draws the note list's multi-selection check; VoiceOver
/// still reads a checkbox.
struct SelectionCheckToggleStyle: ToggleStyle {
    static let spacing = QuillSpacing.space8
    /// Where the label starts, to line up a detail under it.
    static let labelInset = QuillControlSize.checkbox + spacing

    func makeBody(configuration: Configuration) -> some View {
        SelectionCheckToggle(configuration: configuration)
    }
}

extension ToggleStyle where Self == SelectionCheckToggleStyle {
    static var selectionCheck: SelectionCheckToggleStyle { .init() }
}

private struct SelectionCheckToggle: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            configuration.$isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: SelectionCheckToggleStyle.spacing) {
                TurnSelectionCheckbox(isSelected: configuration.isOn)
                configuration.label
            }
            .contentShape(Rectangle())
            .contentShape(.focusEffect, Capsule())
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
        }
    }
}

private struct SettingsRowToggle: View {
    let configuration: ToggleStyleConfiguration
    let controlSize: ControlSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: QuillSpacing.space12) {
            // A click on the words works too, as it did beside a checkbox.
            // VoiceOver reads them from the switch.
            configuration.label
                .foregroundStyle(isEnabled ? .primary : .tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .onTapGesture {
                    if isEnabled { configuration.$isOn.wrappedValue.toggle() }
                }
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(controlSize)
        }
    }
}
