import QuillDesignTokens
import SwiftUI

/// The audio card of a recording that isn't on this device: a download
/// button (a ring with a stop mark while it downloads), flat bars, and what
/// the app shows after them, such as the recorded length. The player's
/// surface without its shadow. Each app decides whether it can be downloaded
/// and runs the download.
public struct NoteAudioDownloadCard<Trailing: View>: View {
    /// What is dimmed while the recording can't be downloaded.
    public enum Dimming: Sendable {
        /// The whole card, its surface too (the Mac).
        case card
        /// Only what is on it (the iPhone).
        case contents
    }

    private let progress: Double?
    private let isEnabled: Bool
    private let dimming: Dimming
    private let downloadLabel: Text
    private let stopLabel: Text
    private let onDownload: () -> Void
    private let onCancel: () -> Void
    private let trailing: Trailing

    /// - Parameters:
    ///   - progress: how far the download got, from 0 to 1; nil while there
    ///     is none.
    ///   - isEnabled: a press starts a download. While one runs, a press
    ///     always stops it.
    ///   - downloadLabel: the button's name; on the Mac also its tooltip.
    ///   - stopLabel: the same while it downloads.
    public init(
        progress: Double?,
        isEnabled: Bool,
        dimming: Dimming,
        downloadLabel: Text,
        stopLabel: Text,
        onDownload: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.progress = progress
        self.isEnabled = isEnabled || progress != nil
        self.dimming = dimming
        self.downloadLabel = downloadLabel
        self.stopLabel = stopLabel
        self.onDownload = onDownload
        self.onCancel = onCancel
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: NoteAudioCardStyle.spacing) {
            button
                .opacity(opacity(of: .contents))
            NoteAudioWaveformBars(levels: [], playedColor: .clear, unplayedColor: NoteAudioCardStyle.flatColor)
                .frame(height: 44)
                .opacity(opacity(of: .contents))
                .accessibilityHidden(true)
            trailing
                .opacity(opacity(of: .contents))
        }
        .noteAudioCardSurface(hasShadow: false)
        .opacity(opacity(of: .card))
    }

    private func opacity(of part: Dimming) -> Double {
        isEnabled || part != dimming ? 1 : 0.6
    }

    private var button: some View {
        let label = progress == nil ? downloadLabel : stopLabel
        return Button {
            if progress != nil { onCancel() } else { onDownload() }
        } label: {
            NoteAudioCircle {
                if let progress {
                    Circle()
                        .trim(from: 0, to: max(0.02, min(progress, 1)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: Self.ringDiameter, height: Self.ringDiameter)
                    Image(systemName: "stop.fill")
                        #if os(iOS)
                        .font(.caption2.weight(.semibold))
                        #else
                        .font(.system(size: 9, weight: .semibold))
                        #endif
                } else {
                    Image(systemName: "arrow.down")
                        #if os(iOS)
                        .font(.footnote.weight(.semibold))
                        #else
                        .font(.system(size: 12, weight: .semibold))
                        #endif
                }
            }
            #if os(iOS)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            #endif
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        #if os(macOS)
        .help(label)
        #endif
        .accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: progress.map { "\(Int(($0 * 100).rounded()))%" } ?? ""))
    }

    /// Just inside the button's edge.
    private static var ringDiameter: CGFloat { NoteAudioCircle<EmptyView>.diameter - 6 }
}
