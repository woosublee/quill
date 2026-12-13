import SwiftUI
import QuillNoteUI
import QuillDesignTokens

/// The note's audio bar: the player when the audio is on this Mac, and a
/// download bar when it is in iCloud. A finished download swaps in the
/// player, which waits for the user to press play.
struct NoteAudioBar: View {
    let item: PipelineHistoryItem
    @ObservedObject var downloader: NoteAudioDownloader
    /// Shows a toast, as other note actions do.
    let onMessage: (String) -> Void
    /// Lets the labelled transcript follow and start playback (#190).
    var position: NotePlaybackPosition?

    @EnvironmentObject private var appState: AppState

    var body: some View {
        switch appState.noteAudioState(for: item) {
        case .none:
            EmptyView()
        case .local:
            if let url = appState.noteBrowserStoredAudioURL(for: item) {
                NoteAudioPlayerView(audioURL: url, onPlay: { appState.markNoteAudioUsed(item.id) }, position: position)
                    // Optimize Storage leaves a recording on screen alone.
                    .onAppear { appState.noteAudioPlayerAppeared(item.id) }
                    .onDisappear { appState.noteAudioPlayerDisappeared(item.id) }
            }
        case let state:
            // One view whether or not it downloads, so starting or stopping
            // keeps the button (and its focus).
            NoteDownloadingAudioBar(
                noteID: item.id,
                state: state,
                feed: downloader.progressFeed,
                duration: recordedDuration,
                onDownload: download,
                onCancel: { appState.cancelNoteAudioDownload(for: item) }
            )
        }
    }

    /// From the recording's start and end, since the file isn't here to read.
    private var recordedDuration: TimeInterval? {
        guard let start = item.recordingStartedAt, let end = item.recordingEndedAt, end > start else { return nil }
        return end.timeIntervalSince(start)
    }

    private func download() {
        Task { @MainActor in
            guard await appState.downloadNoteAudio(for: item) == nil else { return }
            if let message = appState.noteAudioState(for: item).failureToast { onMessage(message) }
        }
    }
}

/// The remote bar, with how far a running download got. It follows each
/// progress step; the note's own state is worked out once, above, when a
/// download starts or ends.
private struct NoteDownloadingAudioBar: View {
    let noteID: UUID
    let state: NoteAudioState
    @ObservedObject var feed: NoteAudioDownloadProgress
    let duration: TimeInterval?
    let onDownload: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NoteRemoteAudioBarView(
            state: state.isDownloading ? .downloading(feed.values[noteID] ?? 0) : state,
            duration: duration,
            onDownload: onDownload,
            onCancel: onCancel
        )
    }
}

/// Audio that isn't on this Mac: a download button (a ring with a stop mark
/// while downloading), flat bars, and the recorded length, or in its place a
/// lasting reason it can't be downloaded (the full sentence on hover).
struct NoteRemoteAudioBarView: View {
    let state: NoteAudioState
    let duration: TimeInterval?
    let onDownload: () -> Void
    let onCancel: () -> Void

    private var isDownloading: Bool {
        if case .downloading = state { return true }
        return false
    }

    var body: some View {
        HStack(spacing: NoteAudioCardStyle.spacing) {
                button
                NoteAudioWaveformBars(levels: [], playedColor: .clear, unplayedColor: NoteAudioCardStyle.flatColor)
                .frame(height: 44)
                .accessibilityHidden(true)
                if let status = state.barStatus {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(state.unavailableMessage ?? status)
                } else if let duration {
                    NoteAudioTimeText(NoteAudioPlayerView.formatDuration(duration))
                }
            }
            // The player's surface without its shadow.
            .noteAudioCardSurface(hasShadow: false)
            .opacity(state.canStartDownload || isDownloading ? 1 : 0.6)
    }

    @ViewBuilder
    private var button: some View {
        Button {
            if isDownloading { onCancel() } else { onDownload() }
        } label: {
            NoteAudioCircle {
                if case .downloading(let fraction) = state {
                    Circle()
                        .trim(from: 0, to: max(0.02, min(fraction, 1)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 30, height: 30)
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9, weight: .semibold))
                } else {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!state.canStartDownload && !isDownloading)
        .help(isDownloading ? "Stop Download" : "Download Audio")
        .accessibilityLabel(Text(isDownloading ? "Stop Download" : "Download Audio"))
        .accessibilityValue(downloadProgressText)
    }

    private var downloadProgressText: Text {
        guard case .downloading(let fraction) = state else { return Text(verbatim: "") }
        return Text(verbatim: "\(Int((fraction * 100).rounded()))%")
    }
}
