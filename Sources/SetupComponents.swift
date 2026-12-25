import SwiftUI
import QuillDesignTokens

/// The step's one button: 320 by 44, filled with ink.
struct SetupPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration)
    }

    private struct Pill: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isEnabled ? SetupColor.onInk : SetupColor.detail)
                .padding(.horizontal, QuillSpacing.space16)
                .frame(width: 320, height: 44)
                .background(isEnabled ? SetupColor.ink : Color.primary.opacity(0.1), in: Capsule())
                .opacity(configuration.isPressed ? 0.8 : 1)
                .contentShape(Capsule())
        }
    }
}

/// A small button in a row, in the same ink.
struct SetupSmallPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(SetupColor.onInk)
            .padding(.horizontal, QuillSpacing.space16)
            .frame(height: 32)
            .background(SetupColor.ink, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

/// A quiet button under or beside something: text alone, or on a plain
/// surface with an edge.
struct SetupQuietButtonStyle: ButtonStyle {
    var hasSurface = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: QuillRadius.radius9, style: .continuous)
        configuration.label
            .padding(.horizontal, hasSurface ? 14 : 16)
            .frame(height: 32)
            .background(hasSurface ? SetupColor.raised(colorScheme) : .clear, in: shape)
            .overlay(shape.strokeBorder(hasSurface ? SetupColor.hairline : .clear))
            .opacity(configuration.isPressed || !isEnabled ? 0.5 : 1)
            .contentShape(shape)
    }
}

/// A capsule with an edge, drawn as one shape inside another: a stroked
/// capsule leaves ticks at its ends.
struct SetupEdgedCapsule: View {
    let fill: Color
    let edge: Color

    var body: some View {
        ZStack {
            Capsule().fill(SetupColor.onInk)
            Capsule().fill(edge)
            Capsule().fill(fill).padding(1)
        }
    }
}

/// One of a list's choices: a round check in ink when chosen, a ring
/// otherwise.
struct SetupCheck: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            if isSelected {
                Circle().fill(SetupColor.ink)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(SetupColor.onInk)
            } else {
                Circle().strokeBorder(SetupColor.ring, lineWidth: 1.5).padding(1)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// A rounded card with an edge, tinted when it is the choice.
struct SetupCardBackground: ViewModifier {
    var isSelected = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: QuillRadius.radius12, style: .continuous)
        content
            .background(isSelected ? SetupColor.selectedFill : SetupColor.raised(colorScheme).opacity(0.6), in: shape)
            .overlay(shape.strokeBorder(isSelected ? SetupColor.selectedStroke : SetupColor.hairline))
            .contentShape(shape)
    }
}

/// A permission: what it is for, and Allow, or "Allowed" once it is. One
/// that was refused opens System Settings.
struct SetupPermissionRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let status: SetupSystem.PermissionStatus
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(SetupColor.detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            switch status {
            case .granted:
                SetupAllowedLabel()
            case .notAsked:
                Button("Allow", action: action)
                    .buttonStyle(SetupSmallPillButtonStyle())
                    .accessibilityHint(Text(title))
            case .refused:
                Button("Open Settings", action: action)
                    .buttonStyle(SetupSmallPillButtonStyle())
                    .accessibilityHint(Text(title))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .modifier(SetupCardBackground())
    }
}

/// Green "Allowed", or another state that needs nothing more.
struct SetupAllowedLabel: View {
    var title: LocalizedStringKey = "Allowed"

    var body: some View {
        Label(title, systemImage: "checkmark")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(QuillColor.statusDone)
    }
}

/// A sentence that needs a look: red for an error, orange for a warning.
struct SetupNotice: View {
    let text: Text
    var isError = false

    var body: some View {
        Label {
            text.foregroundStyle(isError ? QuillColor.issueError : SetupColor.detail)
        } icon: {
            Image(systemName: isError ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? QuillColor.issueError : QuillColor.issueWarning)
        }
        .font(.system(size: 13))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The keys of a shortcut, as on the keyboard. The last one is pressed over
/// and over.
struct SetupKeycaps: View {
    let binding: ShortcutBinding
    let isPressing: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// "Cmd ⌘ + Fn" as ⌘ and fn; a side stays in words ("Right ⌥").
    static func labels(for binding: ShortcutBinding) -> [String] {
        guard !binding.isDisabled else { return [] }
        return binding.displayName.components(separatedBy: " + ").map { name in
            var words = name.components(separatedBy: " ")
            if words.first == "Fn" { return "fn" }
            // "Cmd ⌘": the key has room for the sign alone.
            if words.count > 1, let sign = words.last, ["⌘", "⌃", "⌥", "⇧"].contains(sign) {
                words = words.first.map { ["Left", "Right"].contains($0) ? [$0, sign] : [sign] } ?? words
            }
            return words.joined(separator: " ")
        }
    }

    var body: some View {
        let labels = Self.labels(for: binding)
        // The usual one or two keys at full size; more get smaller to stay
        // inside the card, and then go on two lines.
        ViewThatFits(in: .horizontal) {
            row(labels, last: labels.count, scale: 1)
            row(labels, last: labels.count, scale: 0.85)
            row(labels, last: labels.count, scale: 0.7)
            row(labels, last: labels.count, scale: 0.6)
            VStack(spacing: 5) {
                let half = (labels.count + 1) / 2
                row(Array(labels.prefix(half)), last: labels.count, scale: 0.5)
                row(Array(labels.dropFirst(half)), last: labels.count - half, scale: 0.5)
            }
        }
        .frame(height: 68, alignment: .top)
        .accessibilityHidden(true)
    }

    /// `last`: how many keys are left with these; the last of all is pressed.
    private func row(_ labels: [String], last: Int, scale: CGFloat) -> some View {
        HStack(spacing: 8 * scale) {
            if labels.isEmpty {
                key(localizedCatalogString("Off"), scale: scale).opacity(0.5)
            }
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                if isPressing, index == last - 1 {
                    SetupLoop(period: 2.4, still: 0) { t in
                        key(label, scale: scale).offset(y: 3 * scale * (setupPart(t, 0, 0.2) - setupPart(t, 0.5, 0.7)))
                    }
                } else {
                    key(label, scale: scale)
                }
            }
        }
    }

    private func key(_ label: String, scale: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: QuillRadius.radius12 * scale, style: .continuous)
        return Text(verbatim: label)
            .font(.system(size: 20 * scale, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 12 * scale)
            .frame(
                minWidth: (label.count > 1 ? 76 : 64) * scale, maxWidth: 110 * scale,
                minHeight: 64 * scale, maxHeight: 64 * scale
            )
            .fixedSize()
            .background {
                shape.fill(SetupColor.raised(colorScheme))
                    .shadow(color: .black.opacity(0.1), radius: 12 * scale, y: 12 * scale)
            }
            .overlay(shape.strokeBorder(SetupColor.hairline))
            // The key's thickness.
            .background(shape.fill(SetupColor.raised(colorScheme)).overlay(shape.fill(Color.primary.opacity(0.18))).offset(y: 3 * scale))
    }
}
