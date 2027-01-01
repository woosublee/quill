import QuillDesignTokens
import QuillNoteUI
import QuillProviderCore
import QuillUserIssueCore
import SwiftUI

/// What a model's row offers at its trailing edge.
enum ModelPopoverRowState: Equatable {
    /// Can be picked now.
    case ready
    /// An on-device model that isn't on this Mac yet, or whose files broke.
    case needsDownload(bytes: Int64)
    case downloading(LocalAIDownloadProgress)
    /// Can't be picked here; the reason, when there is one to say.
    case unavailable(reason: String?)
}

struct ModelPopoverRow: Identifiable, Equatable {
    let id: String
    let title: String
    let section: String
    let isSelected: Bool
    let state: ModelPopoverRowState
    var issue: QuillUserIssueRecord? = nil
    /// Why the last download failed, where that isn't an issue record.
    var errorMessage: String? = nil
}

/// Transcription, cleanup, summaries, and speakers in one place: whether each is on and
/// which model it uses. It edits the same settings as Settings › Models, and
/// stays open after a pick. Deleting a model, fallbacks, and vocabulary stay
/// in Settings.
struct ModelPopoverView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var speakers: SpeakerLabelController
    let onOpenSettings: () -> Void

    @State private var tab: ModelFeatureTab = .transcription
    /// The tab whose switch was turned on without a model that can run.
    @State private var needsModelChoice: ModelFeatureTab?

    /// Wide enough for the four titles; English needs more room.
    private var width: CGFloat {
        preferredLocalizedStringLanguage() == "ko" ? 360 : 420
    }

    /// The screen's height less the tabs, the switch, and a margin.
    private static var listHeightLimit: CGFloat {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        return max(160, (screen?.visibleFrame.height ?? 800) - 180)
    }

    /// Speakers need macOS 14 on Apple silicon, so other Macs get no tab.
    private var tabs: [ModelFeatureTab] {
        ModelFeatureTab.available(supportsSpeakers: speakers.isSupported)
    }

    private var isOn: Bool { appState.isModelPopoverFeatureOn(tab) }

    private var isLocked: Bool {
        tab == .transcription && appState.isTranscriptionModelPickLocked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            switchRow
            Divider()
            // Scrolls only when the list is taller than the screen leaves room
            // for, with the tabs and the switch in place.
            CappedHeight(limit: Self.listHeightLimit) {
                ViewThatFits(in: .vertical) {
                    modelList
                    ScrollView { modelList }
                }
            }
        }
        .frame(width: width)
        .clearsInitialFocus()
        .onChange(of: tab) { _ in needsModelChoice = nil }
        #if QUILL_DESIGN_SHOTS
        .onAppear { if let sceneTab = DesignSceneFixture.modelTab { tab = sceneTab } }
        #endif
    }

    private var header: some View {
        HStack(spacing: QuillSpacing.space8) {
            Picker(selection: $tab) {
                ForEach(tabs) { tab in
                    Text(verbatim: localizedCatalogString(tab.tabTitleKey)).tag(tab)
                }
            } label: {
                Text("Models")
            }
            .labelsHidden()
            .quillChoicePickerStyle()
            .frame(maxWidth: .infinity)

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Model Settings")
            .accessibilityLabel(Text("Model Settings"))
        }
        .padding(QuillSpacing.space12)
    }

    private var switchRow: some View {
        // At the title's height, so a longer description never moves the switch.
        HStack(alignment: .top, spacing: QuillSpacing.space12) {
            VStack(alignment: .leading, spacing: QuillSpacing.space2) {
                Text(verbatim: localizedCatalogString(tab.titleKey))
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Toggle(isOn: switchBinding) {
                Text(verbatim: localizedCatalogString(tab.titleKey))
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isLocked)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, QuillSpacing.space12)
    }

    private var detail: String {
        localizedCatalogString(tab.noteKey(
            isOn: isOn,
            needsModelChoice: needsModelChoice == tab && !isOn,
            isTranscriptionOn: appState.transcriptionEnabled,
            isLocked: isLocked
        ) ?? tab.descriptionKey)
    }

    private var switchBinding: Binding<Bool> {
        Binding(
            get: { isOn },
            set: { newValue in
                let isApplied = appState.setModelPopoverFeature(tab, isOn: newValue)
                needsModelChoice = isApplied ? nil : tab
            }
        )
    }

    private var modelList: some View {
        let rows = appState.modelPopoverRows(for: tab)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(["Cloud", "On This Mac"], id: \.self) { section in
                let sectionRows = rows.filter { $0.section == section }
                if !sectionRows.isEmpty {
                    Text(verbatim: localizedCatalogString(section))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, QuillSpacing.space8)
                        .padding(.top, QuillSpacing.space8)
                        .padding(.bottom, QuillSpacing.space2)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(sectionRows) { row in
                        ModelPopoverRowView(
                            row: row,
                            isLocked: isLocked,
                            onPick: { pick(row) },
                            onDownload: { download(row) },
                            onCancel: { appState.cancelModelPopoverDownload(row.id, for: tab) }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, QuillSpacing.space8)
        .padding(.bottom, QuillSpacing.space8)
    }

    private func pick(_ row: ModelPopoverRow) {
        needsModelChoice = nil
        appState.pickModelPopoverRow(row.id, for: tab)
    }

    private func download(_ row: ModelPopoverRow) {
        needsModelChoice = nil
        appState.downloadModelPopoverRow(row.id, for: tab)
    }
}

/// Its one child at its own height, up to a limit.
private struct CappedHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct ModelPopoverRowView: View {
    let row: ModelPopoverRow
    let isLocked: Bool
    let onPick: () -> Void
    let onDownload: () -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var canPick: Bool { row.state == .ready && !isLocked }

    var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space4) {
            HStack(spacing: QuillSpacing.space8) {
                Button(action: onPick) {
                    HStack(spacing: QuillSpacing.space8) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 12)
                            .opacity(row.isSelected ? 1 : 0)
                            .accessibilityHidden(true)
                        Text(verbatim: row.title)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canPick)
                .accessibilityAddTraits(row.isSelected ? .isSelected : [])
                .help(Text(verbatim: row.title))

                trailing
            }
            if let issue = row.issue {
                QuillUserIssueView(presentation: issue.presentation(), style: .inline)
                    .padding(.bottom, QuillSpacing.space4)
            } else if let message = row.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(QuillColor.issueWarning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, QuillSpacing.space4)
            }
        }
        .padding(.horizontal, QuillSpacing.space8)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovered && canPick ? QuillColor.fillHover.color(for: colorScheme) : .clear)
        }
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var trailing: some View {
        switch row.state {
        case .ready:
            EmptyView()
        case .needsDownload(let bytes):
            Text(verbatim: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize()
            // The iPhone sheet's button: the arrow and the word.
            Button(action: onDownload) {
                HStack(spacing: QuillSpacing.space4) {
                    Image(systemName: "arrow.down.to.line")
                    Text("Download")
                }
            }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(isLocked)
                .accessibilityLabel(Text(verbatim: "\(localizedCatalogString("Download")), \(row.title)"))
        case .downloading(let progress):
            if progress.isCancelled {
                Text(verbatim: progress.localizedDisplayText())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else {
                ModelDownloadProgressView(
                    progress: progress,
                    cancelLabel: "Cancel Local AI model download",
                    onCancel: onCancel
                )
            }
        case .unavailable(let reason):
            if let reason {
                Text(verbatim: reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}
