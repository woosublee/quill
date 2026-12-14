import QuillDesignTokens
import QuillNoteCore
import QuillSummaryGenerationCore
import SwiftUI

/// The summary's quote locator, for the labelled transcript.
enum MeetingSummarySourceLocatorBridge {
    static func range(of quote: String, in transcript: String) -> Range<String.Index>? {
        MeetingSummarySourceLocator.range(of: quote, in: transcript)
    }
}

/// Names offered while naming a speaker. They only save typing: any name can
/// be typed, and nothing here recognizes a voice.
struct SpeakerNameSuggestions {
    struct Item: Identifiable, Equatable {
        let name: String
        /// The note a name from another note was used in.
        let detail: String?
        var id: String { name }
    }

    let attendees: [Item]
    let recent: [Item]

    /// Attendees with nothing typed, or recent names when there are none;
    /// with a name typed, what matches in both.
    func matching(_ typed: String, unchanged: Bool) -> (titleKey: String, items: [Item])? {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty || unchanged {
            if !attendees.isEmpty { return ("Calendar Attendees", Array(attendees.prefix(8))) }
            return recent.isEmpty ? nil : ("Recently Used Names", recent)
        }
        var seen = Set<String>()
        let found = (attendees + recent).filter {
            $0.name.localizedCaseInsensitiveContains(typed) && seen.insert($0.name).inserted
        }
        guard !found.isEmpty, found.map(\.name) != [typed] else { return nil }
        return ("Suggestions", Array(found.prefix(8)))
    }

    /// A typed name nobody on the attendee list has.
    func isUnlisted(_ typed: String) -> Bool {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        return !typed.isEmpty && !attendees.isEmpty
            && !(attendees + recent).contains { $0.name.localizedCaseInsensitiveContains(typed) }
    }
}

/// The popover that names a speaker.
struct SpeakerNameEditor: View {
    let speaker: NoteSpeakerLabels.Speaker
    let suggestions: SpeakerNameSuggestions
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    init(
        speaker: NoteSpeakerLabels.Speaker, suggestions: SpeakerNameSuggestions,
        onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) {
        self.speaker = speaker
        self.suggestions = suggestions
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: speaker.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space8) {
            TextField(text: $name, prompt: Text(verbatim: SpeakerLabelController.name(of: .init(id: speaker.id)))) {
                Text("Name")
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onSubmit { onSave(name) }
            if let found = suggestions.matching(name, unchanged: name == (speaker.name ?? "")) {
                Text(LocalizedStringKey(found.titleKey))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(found.items) { item in SuggestionRow(item: item) { onSave(item.name) } }
                }
            } else if suggestions.isUnlisted(name), name != (speaker.name ?? "") {
                Text("This name isn't on the attendee list. You can save it as it is.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: QuillSpacing.space8) {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Save") { onSave(name) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(QuillSpacing.space12)
        .frame(width: 270)
        .onAppear { isFocused = true }
    }

    private struct SuggestionRow: View {
        let item: SpeakerNameSuggestions.Item
        let action: () -> Void
        @State private var isHovered = false
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            Button(action: action) {
                HStack(spacing: QuillSpacing.space8) {
                    Text(verbatim: item.name).lineLimit(1)
                    Spacer(minLength: QuillSpacing.space8)
                    if let detail = item.detail {
                        Text(verbatim: detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, QuillSpacing.space8)
                .padding(.vertical, QuillSpacing.space4)
                .background(
                    QuillColor.fillSelected.color(for: colorScheme).opacity(isHovered ? 1 : 0),
                    in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
        }
    }
}

/// Edit Speakers: names, merging, and splitting one in two.
struct SpeakerManageSheet: View {
    let labels: NoteSpeakerLabels
    let suggestions: SpeakerNameSuggestions
    let onEdit: SpeakerEdit
    let onClose: () -> Void

    @State private var renamed: Int?
    @State private var divided: Int?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let divided, let speaker = labels.speaker(divided) {
            SpeakerDivideView(labels: labels, speaker: speaker) { ids in
                onEdit(localizedCatalogString("Speaker changed")) { $0.move(ids, to: .newSpeaker) }
                self.divided = nil
            } onCancel: {
                self.divided = nil
            }
        } else {
            manage
                #if QUILL_DESIGN_SHOTS
                .onAppear {
                    if DesignSceneFixture.active == .speakersDivide { divided = labels.speakers.first?.id }
                }
                #endif
        }
    }

    private var manage: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space16) {
            VStack(alignment: .leading, spacing: QuillSpacing.space4) {
                Text("Edit Speakers").font(.system(size: 18, weight: .semibold))
                Text("Name speakers, merge them, or split one in two.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: QuillSpacing.space6) {
                    ForEach(labels.speakers) { speaker in row(speaker) }
                }
            }
            .frame(height: min(CGFloat(labels.speakers.count) * 56, 340))
            HStack {
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(QuillSpacing.space24)
        .frame(width: 460)
        .onExitCommand(perform: onClose)
    }

    private func row(_ speaker: NoteSpeakerLabels.Speaker) -> some View {
        HStack(spacing: QuillSpacing.space10) {
            SpeakerDot(speaker: speaker.id, size: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: SpeakerLabelController.name(of: speaker))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: localizedCatalogFormat(
                    "%@ · %lld turns", NoteAudioDuration.text(labels.talkTime(of: speaker.id)),
                    Int64(labels.turnCount(of: speaker.id))))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Rename…") { renamed = speaker.id }
                Menu("Merge with") {
                    ForEach(labels.speakers.filter { $0.id != speaker.id }) { other in
                        Button { merge(speaker, into: other) } label: {
                            Text(verbatim: SpeakerLabelController.name(of: other))
                        }
                    }
                }
                .disabled(labels.speakers.count < 2)
                Button("Split in Two…") { divided = speaker.id }
                    .disabled(labels.turnCount(of: speaker.id) < 2)
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 26, height: 26)
                    .background(QuillColor.fillChip.color(for: colorScheme), in: Circle())
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: localizedCatalogFormat(
                "More for %@", SpeakerLabelController.name(of: speaker))))
            .popover(isPresented: Binding(
                get: { renamed == speaker.id },
                set: { if !$0, renamed == speaker.id { renamed = nil } }
            )) {
                SpeakerNameEditor(speaker: speaker, suggestions: suggestions) { name in
                    onEdit(localizedCatalogString("Speaker renamed")) { $0.rename(speaker.id, to: name) }
                    renamed = nil
                } onCancel: {
                    renamed = nil
                }
            }
        }
        .padding(.horizontal, QuillSpacing.space10)
        .frame(height: 50)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: QuillRadius.radius8))
        .overlay(
            RoundedRectangle(cornerRadius: QuillRadius.radius8)
                .strokeBorder(QuillColor.hairline.color(for: colorScheme)))
    }

    private func merge(_ speaker: NoteSpeakerLabels.Speaker, into other: NoteSpeakerLabels.Speaker) {
        let message = localizedCatalogFormat(
            "Merged %@ into %@", SpeakerLabelController.name(of: speaker), SpeakerLabelController.name(of: other))
        onEdit(message) { $0.merge(speaker.id, into: other.id) }
    }
}

/// Two people found as one: pick which turns are someone else's.
private struct SpeakerDivideView: View {
    let labels: NoteSpeakerLabels
    let speaker: NoteSpeakerLabels.Speaker
    let onDivide: (Set<UUID>) -> Void
    let onCancel: () -> Void

    @State private var moved = Set<UUID>()
    @State private var last: UUID?

    private var turns: [(turn: NoteSpeakerLabels.Turn, text: String)] {
        labels.turnTexts.filter { $0.turn.speaker == speaker.id }
    }

    var body: some View {
        let turns = turns
        let name = SpeakerLabelController.name(of: speaker)
        VStack(alignment: .leading, spacing: QuillSpacing.space16) {
            VStack(alignment: .leading, spacing: QuillSpacing.space4) {
                Text(verbatim: localizedCatalogFormat("Split %@ in Two", name))
                    .font(.system(size: 18, weight: .semibold))
                Text(verbatim: localizedCatalogFormat(
                    "Choose New Speaker for what someone else says. %lld of %lld turns move.",
                    Int64(moved.count), Int64(turns.count)))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(turns, id: \.turn.id) { entry in
                        HStack(spacing: QuillSpacing.space10) {
                            Text(verbatim: NoteAudioDuration.text(entry.turn.start))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)
                            Text(verbatim: entry.text)
                                .lineLimit(1)
                                .help(entry.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Picker(selection: Binding(
                                get: { moved.contains(entry.turn.id) },
                                set: { choose(entry.turn.id, isMoved: $0, in: turns.map(\.turn.id)) }
                            )) {
                                Text(verbatim: name).tag(false)
                                Text("New Speaker").tag(true)
                            } label: {
                                Text(verbatim: entry.text)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .fixedSize()
                        }
                        .padding(.vertical, QuillSpacing.space6)
                        Divider()
                    }
                }
            }
            .frame(height: min(CGFloat(turns.count) * 34 + 8, 360))
            HStack {
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Split") { onDivide(moved) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(moved.isEmpty || moved.count == turns.count)
            }
        }
        .padding(QuillSpacing.space24)
        .frame(width: 580)
    }

    /// Shift changes everything between this turn and the last one chosen.
    private func choose(_ id: UUID, isMoved: Bool, in ids: [UUID]) {
        var changed: ArraySlice<UUID> = [id]
        if NSEvent.modifierFlags.contains(.shift), let last,
           let from = ids.firstIndex(of: last), let to = ids.firstIndex(of: id) {
            changed = ids[min(from, to)...max(from, to)]
        }
        if isMoved { moved.formUnion(changed) } else { moved.subtract(changed) }
        last = id
    }
}

/// The confirmations of the speaker button's menu.
struct SpeakerConfirmations: ViewModifier {
    @Binding var asksToRedo: Bool
    @Binding var asksToDelete: Bool
    let onRedo: () -> Void
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Find the speakers again?", isPresented: $asksToRedo, titleVisibility: .visible) {
                Button("Find Again", role: .destructive, action: onRedo)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The names and corrections you made are replaced. The transcript stays the same.")
            }
            // A view of its own: two dialogs on one view show only the last.
            .background {
                Color.clear.confirmationDialog(
                    "Delete the speakers?", isPresented: $asksToDelete, titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive, action: onDelete)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The names and corrections you made are deleted. The transcript stays the same, and you can find the speakers again.")
                }
            }
    }
}

/// Shown the first time, before the models are here.
struct SpeakerModelSheet: View {
    let onDownload: () -> Void
    let onCancel: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space16) {
            VStack(alignment: .leading, spacing: QuillSpacing.space6) {
                Text("Finding speakers needs a model").font(.system(size: 18, weight: .semibold))
                Text("You download it once. You can delete it in Settings › Models.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SpeakerModelDescription()
                .padding(QuillSpacing.space10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: QuillRadius.radius6))
                .overlay(
                    RoundedRectangle(cornerRadius: QuillRadius.radius6)
                        .strokeBorder(QuillColor.hairline.color(for: colorScheme)))
            HStack {
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Download and Find Speakers", action: onDownload)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(QuillSpacing.space24)
        .frame(width: 420)
    }
}

struct SpeakerModelDescription: View {
    var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space2) {
            HStack(alignment: .firstTextBaseline, spacing: QuillSpacing.space6) {
                Text(verbatim: SpeakerLabelModel.displayName).font(.caption.weight(.semibold))
                Text(verbatim: ByteCountFormatter.string(
                    fromByteCount: SpeakerLabelModel.totalBytes, countStyle: .file))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: localizedCatalogFormat(
                "Listens to the recording and tells up to %lld people apart. Runs only on this Mac.",
                Int64(SpeakerLabelModel.maximumSpeakers)))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Settings › Models › Speakers.
struct SpeakerLabelSettingsSection: View {
    @ObservedObject var speakers: SpeakerLabelController
    @Binding var isOn: Bool
    @State private var asksToDelete = false

    var body: some View {
        if speakers.isSupported {
            HStack {
                Text("Listens to a recording and labels who said what. It runs only when you press the speaker button in a note.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("Speakers")
            }
            VStack(alignment: .leading, spacing: QuillSpacing.space6) {
                HStack(spacing: QuillSpacing.space10) {
                    SpeakerModelDescription().frame(maxWidth: .infinity, alignment: .leading)
                    action
                }
                if let error = speakers.modelError {
                    Label(Self.message(error), systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(QuillColor.issueWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(QuillSpacing.space8)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(QuillRadius.radius6)
            .confirmationDialog("Delete model?", isPresented: $asksToDelete, titleVisibility: .visible) {
                Button("Delete Model", role: .destructive) { speakers.deleteModel() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Speakers already labelled in your notes stay.")
            }
            Text(isOn
                ? "People talking at the same time may be labelled wrong."
                : "Speakers are off. Speakers already labelled in your notes stay.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Label("Speaker labels need macOS 14 or later on a Mac with Apple silicon.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch speakers.model {
        case .installed:
            HStack(spacing: QuillSpacing.space8) {
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(QuillColor.statusDone)
                Button { asksToDelete = true } label: { Image(systemName: "trash") }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!speakers.work.isEmpty)
                    .accessibilityLabel("Delete Model")
            }
        case .downloading(let bytes):
            ModelDownloadProgressView(
                progress: LocalAIDownloadProgress(
                    downloadedBytes: bytes, totalBytes: SpeakerLabelModel.totalBytes),
                cancelLabel: "Cancel speaker model download"
            ) {
                speakers.cancelModelInstall()
            }
        case .notInstalled:
            HStack(spacing: QuillSpacing.space8) {
                // Off, the model can still be deleted to free its space.
                Button("Download") { speakers.installModel() }
                    .disabled(!isOn)
                if speakers.hasPartialModel {
                    Button { speakers.deleteModel() } label: { Image(systemName: "trash") }
                        .help("Delete the part already downloaded")
                        .accessibilityLabel("Delete the part already downloaded")
                }
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    static func message(_ error: SpeakerLabelModelInstallError) -> String {
        switch error {
        case .download: localizedCatalogString("The model couldn't be downloaded. Check your connection and try again.")
        case .verification: localizedCatalogString("The downloaded model couldn't be verified. Try again.")
        case .noSpace: localizedCatalogString("There isn't enough free space for the model.")
        }
    }
}
