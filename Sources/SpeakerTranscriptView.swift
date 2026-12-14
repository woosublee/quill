import AppKit
import QuillDesignTokens
import QuillNoteCore
import QuillNoteUI
import QuillSummaryGenerationCore
import SwiftUI

/// Where the note's player is, so the labelled transcript can follow it and
/// play from a turn's time (#190).
@MainActor
final class NotePlaybackPosition: ObservableObject {
    /// Nil while nothing plays.
    @Published var playingTime: TimeInterval?
    /// Set by the player while it's on screen.
    @Published var playFrom: ((TimeInterval) -> Void)?
}

/// A correction the person made, with what to tell them.
typealias SpeakerEdit = (_ message: String, _ change: (inout NoteSpeakerLabels) -> Void) -> Void

/// The transcript as turns: the speaker above what they say. The text stays
/// editable in place, like the plain transcript.
struct SpeakerTranscriptView: View {
    let noteID: UUID
    let labels: NoteSpeakerLabels
    /// Who the calendar says was there, then names from other notes.
    let suggestions: NoteSpeakerNameSuggestions
    let highlightedQuote: String?
    let bottomInset: CGFloat
    let topFadeHeight: CGFloat
    /// Not observed: it changes ten times a second while a recording plays,
    /// and only the turn being played matters here.
    let position: NotePlaybackPosition
    @Binding var isSelecting: Bool
    let onEdit: SpeakerEdit
    let onTextChange: (UUID, String) -> Void
    let onManage: () -> Void

    @State private var selection = Set<UUID>()
    @State private var lastSelected: UUID?
    @State private var playingTurn: UUID?
    @State private var canPlay = false
    @State private var navigator = SpeakerTurnNavigator()
    @State private var renamedOnStrip: Int?
    @State private var renamedOnTurn: UUID?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if isSelecting { selectionHeader } else { strip }
            }
            .frame(height: 28)
            .padding(.horizontal, QuillSpacing.space40)
            .padding(.top, QuillSpacing.space10)
            ScrollViewReader { scroll in
                let _ = prepareNavigator(scroll)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: QuillSpacing.space4) {
                        ForEach(rows) { row in
                            turnRow(row).id(row.id)
                        }
                    }
                    .padding(.horizontal, QuillSpacing.space40 - QuillSpacing.space12)
                    .padding(.top, topFadeHeight)
                    .padding(.bottom, bottomInset)
                }
                .background { SelectionHost(navigator: navigator) }
                .topScrollFade(height: topFadeHeight)
                .onAppear { show(quote: highlightedQuote, scroll) }
                .onChange(of: highlightedQuote) { show(quote: $0, scroll) }
            }
        }
        .overlay(alignment: .bottom) {
            if isSelecting { moveBar }
        }
        .onReceive(position.$playingTime) { time in
            let turn = time.flatMap { time in labels.turn(atTime: time)?.id }
            if turn != playingTurn { playingTurn = turn }
        }
        .onReceive(position.$playFrom) { canPlay = $0 != nil }
        .onChange(of: labels.turns.map(\.id)) { ids in
            selection.formIntersection(ids)
            if navigator.selectedPlaces == nil { navigator.clearSelection() }
        }
        .onChange(of: isSelecting) { if $0 { navigator.clearSelection() } }
        .onExitCommand {
            if isSelecting { endSelecting() }
        }
        .onDisappear { isSelecting = false }
        #if QUILL_DESIGN_SHOTS
        .onAppear {
            if DesignSceneFixture.active == .speakersRename {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { renamedOnStrip = 3 }
            }
            if DesignSceneFixture.active == .speakersSelecting {
                selection = Set(labels.turns.filter { $0.speaker == 3 }.map(\.id))
            }
        }
        #endif
    }

    private var rows: [NoteSpeakerLabels.DisplayTurn] { labels.displayTurns(highlighting: quoteRange) }

    private var quoteRange: NSRange? {
        highlightedQuote
            .flatMap { MeetingSummarySourceLocator.range(of: $0, in: labels.transcript) }
            .map { NSRange($0, in: labels.transcript) }
    }

    private func prepareNavigator(_ scroll: ScrollViewProxy) {
        navigator.order = labels.turns.map(\.id)
        navigator.reveal = { scroll.scrollTo($0) }
        let labels = labels
        navigator.textLength = { id in
            labels.turnTexts.first { $0.turn.id == id }?.text.utf16.count ?? 0
        }
        navigator.copiedText = { start, end in
            labels.namedText(
                from: (start.turn, start.offset), to: (end.turn, end.offset),
                name: SpeakerLabelController.name(of:), time: NoteAudioDuration.text)
        }
        navigator.coveredTop = topFadeHeight
        navigator.coveredBottom = bottomInset
    }

    private func show(quote: String?, _ scroll: ScrollViewProxy) {
        guard quote != nil, let range = quoteRange, let turn = labels.turn(atUTF16Offset: range.location) else { return }
        // After the list has laid out.
        DispatchQueue.main.async { scroll.scrollTo(turn.id, anchor: .center) }
    }

    // MARK: The strip above the transcript

    private var strip: some View {
        HStack(spacing: QuillSpacing.space6) {
            // The button follows the last name, and stays in view when the
            // names don't fit and scroll.
            ViewThatFits(in: .horizontal) {
                chips
                ScrollView(.horizontal, showsIndicators: false) { chips }
            }
            Button(action: onManage) {
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(QuillColor.fillChip.color(for: colorScheme), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Edit Speakers")
            .accessibilityLabel("Edit Speakers")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chips: some View {
        HStack(spacing: QuillSpacing.space6) {
            ForEach(labels.speakers) { speaker in chip(speaker) }
        }
    }

    private func chip(_ speaker: NoteSpeakerLabels.Speaker) -> some View {
        Button { renamedOnStrip = speaker.id } label: {
            NoteSpeakerChip(
                color: speaker.shownColor, name: SpeakerLabelController.name(of: speaker),
                time: NoteAudioDuration.text(labels.talkTime(of: speaker.id)))
        }
        .buttonStyle(.plain)
        .help("Name this speaker")
        .popover(isPresented: Binding(
            get: { renamedOnStrip == speaker.id },
            set: { if !$0, renamedOnStrip == speaker.id { renamedOnStrip = nil } }
        ), arrowEdge: .bottom) {
            nameEditor(speaker) { renamedOnStrip = nil }
        }
    }

    private func nameEditor(_ speaker: NoteSpeakerLabels.Speaker, close: @escaping () -> Void) -> some View {
        SpeakerNameEditor(speaker: speaker, suggestions: suggestions) { name, color in
            SpeakerNameEditor.save(name, color, for: speaker, onEdit)
            close()
        } onCancel: {
            close()
        }
    }

    // MARK: A turn

    private func turnRow(_ row: NoteSpeakerLabels.DisplayTurn) -> some View {
        let isSelected = selection.contains(row.id)
        let isPlaying = playingTurn == row.id
        return HStack(alignment: .top, spacing: QuillSpacing.space10) {
            if isSelecting {
                TurnSelectionCheckbox(isSelected: isSelected).padding(.top, 1)
            }
            VStack(alignment: .leading, spacing: QuillSpacing.space2) {
                HStack(spacing: QuillSpacing.space8) {
                    speakerButton(row.turn)
                    timeButton(row.turn, isPlaying: isPlaying)
                    if row.turn.overlaps {
                        NoteSpeakerOverlapBadge(localizedCatalogString("Overlap"))
                            .help("People talk at the same time here, so the speaker may be wrong.")
                    }
                }
                .frame(height: 20)
                SpeakerTurnText(
                    id: row.id,
                    noteID: noteID,
                    navigator: navigator,
                    text: row.text,
                    highlight: row.highlight,
                    isEditable: !isSelecting,
                    otherSpeakers: labels.speakers.filter { $0.id != row.turn.speaker },
                    onChange: { onTextChange(row.id, $0) },
                    onSplit: { offset, target in
                        onEdit(localizedCatalogString("Speaker changed")) {
                            $0.split(row.id, at: row.leading + offset, to: target)
                        }
                    }
                )
            }
        }
        .padding(.horizontal, QuillSpacing.space12)
        .padding(.vertical, QuillSpacing.space6)
        .background {
            RoundedRectangle(cornerRadius: QuillRadius.radius8)
                .fill(QuillColor.accentTintSelected.color(for: colorScheme))
                .opacity(isSelected || (isPlaying && !isSelecting) ? 1 : 0)
        }
        .overlay {
            // While choosing turns, all of a turn is one button.
            if isSelecting {
                Button { toggle(row.id) } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "\(name(row.turn.speaker)), \(row.text)"))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func name(_ speaker: Int?) -> String {
        SpeakerLabelController.name(of: labels.speaker(speaker))
    }

    private func speakerButton(_ turn: NoteSpeakerLabels.Turn) -> some View {
        Menu {
            ForEach(labels.speakers) { speaker in
                Toggle(isOn: Binding(get: { speaker.id == turn.speaker }, set: { _ in
                    guard speaker.id != turn.speaker else { return }
                    move([turn.id], to: .speaker(speaker.id))
                })) { Text(verbatim: SpeakerLabelController.name(of: speaker)) }
            }
            Button("New Speaker") { move([turn.id], to: .newSpeaker) }
            Divider()
            if turn.speaker != nil {
                Button { renamedOnTurn = turn.id } label: {
                    Text(verbatim: localizedCatalogFormat("Rename %@…", name(turn.speaker)))
                }
            }
            Button("Select Several…") {
                selection = [turn.id]
                lastSelected = turn.id
                isSelecting = true
            }
        } label: {
            NoteSpeakerName(color: labels.speaker(turn.speaker)?.shownColor, name: name(turn.speaker))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Change the speaker")
        .popover(isPresented: Binding(
            get: { renamedOnTurn == turn.id },
            set: { if !$0, renamedOnTurn == turn.id { renamedOnTurn = nil } }
        ), arrowEdge: .bottom) {
            if let speaker = labels.speaker(turn.speaker) {
                nameEditor(speaker) { renamedOnTurn = nil }
            }
        }
    }

    private func timeButton(_ turn: NoteSpeakerLabels.Turn, isPlaying: Bool) -> some View {
        let text = NoteAudioDuration.text(turn.start)
        return Button { position.playFrom?(turn.start) } label: {
            Text(verbatim: text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isPlaying ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canPlay)
        .help("Play from here")
        .accessibilityLabel(Text(verbatim: localizedCatalogFormat("Play from %@", text)))
    }

    // MARK: Moving several turns

    private var selectionHeader: some View {
        HStack {
            Text(verbatim: localizedCatalogFormat("%lld selected", Int64(selection.count)))
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Button("Done", action: endSelecting).buttonStyle(SidebarCapsuleButtonStyle())
        }
    }

    private var moveBar: some View {
        HStack(spacing: QuillSpacing.space8) {
            Text("Move to").font(.system(size: 12)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: QuillSpacing.space8) {
                    ForEach(targets) { speaker in
                        Button { moveSelection(to: .speaker(speaker.id)) } label: {
                            HStack(spacing: QuillSpacing.space6) {
                                NoteSpeakerDot(color: speaker.shownColor)
                                Text(verbatim: SpeakerLabelController.name(of: speaker))
                            }
                        }
                    }
                    Button { moveSelection(to: .newSpeaker) } label: { Label("New Speaker", systemImage: "plus") }
                }
                .buttonStyle(SidebarCapsuleButtonStyle())
            }
            .fixedSize(horizontal: labels.speakers.count <= 4, vertical: true)
        }
        .disabled(selection.isEmpty)
        .padding(.leading, QuillSpacing.space16)
        .padding(.trailing, QuillSpacing.space12)
        .frame(height: QuillControlSize.noteToolbar)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(QuillColor.strokeGlass.color(for: colorScheme), lineWidth: 0.6))
        .quillShadow(.glass)
        .padding(.horizontal, QuillSpacing.space40)
        .padding(.bottom, QuillSpacing.space20)
        .overrideCursor(.arrow)
    }

    /// Everyone, except the one all the chosen turns already belong to.
    private var targets: [NoteSpeakerLabels.Speaker] {
        let current = Set(labels.turns.filter { selection.contains($0.id) }.map(\.speaker))
        guard current.count == 1, let only = current.first else { return labels.speakers }
        return labels.speakers.filter { $0.id != only }
    }

    private func toggle(_ id: UUID) {
        let ids = labels.turns.map(\.id)
        if NSEvent.modifierFlags.contains(.shift), let lastSelected,
           let from = ids.firstIndex(of: lastSelected), let to = ids.firstIndex(of: id) {
            selection.formUnion(ids[min(from, to)...max(from, to)])
        } else if selection.remove(id) == nil {
            selection.insert(id)
        }
        lastSelected = id
    }

    private func endSelecting() {
        isSelecting = false
        selection = []
        lastSelected = nil
    }

    private func moveSelection(to target: NoteSpeakerLabels.Target) {
        let ids = selection
        endSelecting()
        move(ids, to: target)
    }

    private func move(_ ids: Set<UUID>, to target: NoteSpeakerLabels.Target) {
        onEdit(localizedCatalogString("Speaker changed")) { $0.move(ids, to: target) }
    }
}

private struct SelectionHost: NSViewRepresentable {
    let navigator: SpeakerTurnNavigator

    func makeNSView(context: Context) -> SpeakerSelectionHost {
        let host = SpeakerSelectionHost()
        host.setAccessibilityElement(false)
        return host
    }

    func updateNSView(_ host: SpeakerSelectionHost, context: Context) {
        host.navigator = navigator
        navigator.host = host
    }
}

/// One turn's text, editable in place. "Different Speaker from Here" in its
/// menu cuts it at the cursor.
private struct SpeakerTurnText: NSViewRepresentable {
    let id: UUID
    let noteID: UUID
    let navigator: SpeakerTurnNavigator
    let text: String
    let highlight: NSRange?
    let isEditable: Bool
    let otherSpeakers: [NoteSpeakerLabels.Speaker]
    let onChange: (String) -> Void
    let onSplit: (Int, NoteSpeakerLabels.Target) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> TurnTextView {
        let view = TurnTextView(frame: .zero)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.enabledTextCheckingTypes = 0
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setAccessibilityLabel(localizedCatalogString("Transcript"))
        view.delegate = context.coordinator
        context.coordinator.view = view
        view.onFocusChange = { [weak coordinator = context.coordinator] focused in
            if !focused { coordinator?.leave() }
        }
        view.makeMenu = { [weak coordinator = context.coordinator] menu in coordinator?.addSplitItems(to: menu) }
        return view
    }

    func updateNSView(_ view: TurnTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.isEditable = isEditable
        view.turn = (navigator, id)
        // Typed text waiting to be saved, or a character being composed, is
        // never replaced.
        if view.string != text, !coordinator.hasPendingEdit, !view.hasMarkedText(),
           // Spaces typed at an end aren't kept; they stay on screen meanwhile.
           !(coordinator.isFocused && view.string.trimmingCharacters(in: .whitespacesAndNewlines) == text) {
            let selection = view.selectedRange()
            view.textStorage?.setAttributedString(
                NSAttributedString(string: text, attributes: NoteTextView.transcriptAttributes))
            view.typingAttributes = NoteTextView.transcriptAttributes
            view.undoManager?.removeAllActions()
            view.setSelectedRange(NSRange(location: min(selection.location, text.utf16.count), length: 0))
            coordinator.shownHighlight = nil
            coordinator.shownSelection = nil
            view.invalidateIntrinsicContentSize()
        }
        navigator.register(view, for: id) { [weak coordinator] in coordinator?.paint(selection: $0) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TurnTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }

    static func dismantleNSView(_ view: TurnTextView, coordinator: Coordinator) {
        // Not during the SwiftUI update that removes the view.
        DispatchQueue.main.async { coordinator.commit(isLeaving: true) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SpeakerTurnText?
        weak var view: TurnTextView?
        var shownHighlight: NSRange?
        var shownSelection: NSRange?
        private var timer: Timer?
        private var pending: String?
        private let undo = UndoManager()
        private var saveTyping: NSObjectProtocol?

        override init() {
            super.init()
            saveTyping = NotificationCenter.default.addObserver(
                forName: SpeakerLabelController.saveTyping, object: nil, queue: nil
            ) { [weak self] notification in
                let noteID = notification.object as? UUID
                MainActor.assumeIsolated {
                    guard let self, self.parent?.noteID == noteID else { return }
                    self.commit(isLeaving: true)
                }
            }
        }

        deinit {
            if let saveTyping { NotificationCenter.default.removeObserver(saveTyping) }
        }

        var hasPendingEdit: Bool { pending != nil }
        var isFocused: Bool { view.map { $0.window?.firstResponder === $0 } ?? false }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let parent else { return false }
            return parent.navigator.handle(command, in: textView, of: parent.id)
        }

        func leave() {
            if let view, let parent {
                parent.navigator.leaves(.init(turn: parent.id, offset: view.selectedRange().location))
            }
            commit(isLeaving: true)
        }

        /// The summary's quote, and over it this turn's part of a selection
        /// that runs over several.
        func paint(selection: NSRange?) {
            let highlight = parent?.highlight
            guard shownHighlight != highlight || shownSelection != selection, let storage = view?.textStorage
            else { return }
            storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: storage.length))
            if let highlight, NSMaxRange(highlight) <= storage.length {
                storage.addAttribute(
                    .backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.28), range: highlight)
            }
            if let selection, NSMaxRange(selection) <= storage.length {
                storage.addAttribute(
                    .backgroundColor, value: NSColor.selectedTextBackgroundColor, range: selection)
            }
            shownHighlight = highlight
            shownSelection = selection
        }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            pending = view.string
            view.invalidateIntrinsicContentSize()
            timer?.invalidate()
            let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.commit(isLeaving: false) }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        /// Saves what was typed. A turn left empty is removed only once the
        /// cursor leaves it, so its text can be typed again.
        func commit(isLeaving: Bool) {
            timer?.invalidate()
            guard let text = pending else { return }
            if !isLeaving, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            pending = nil
            parent?.onChange(text)
        }

        func addSplitItems(to menu: NSMenu) {
            guard let view, let parent, view.isEditable else { return }
            // Before the word the cursor is in, never through it.
            let cursor = view.selectedRange().location
            let word = view.selectionRange(
                forProposedRange: NSRange(location: cursor, length: 0), granularity: .selectByWord)
            let offset = word.location < cursor && cursor < NSMaxRange(word) ? word.location : cursor
            let text = view.string as NSString
            let hasTextOnBothSides = [text.substring(to: offset), text.substring(from: offset)]
                .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let item = NSMenuItem(
                title: localizedCatalogString("Different Speaker from Here"), action: nil, keyEquivalent: "")
            item.isEnabled = hasTextOnBothSides
            if hasTextOnBothSides {
                let speakers = NSMenu()
                for speaker in parent.otherSpeakers {
                    speakers.addItem(splitItem(
                        SpeakerLabelController.name(of: speaker), .speaker(speaker.id), offset))
                }
                speakers.addItem(splitItem(localizedCatalogString("New Speaker"), .newSpeaker, offset))
                item.submenu = speakers
            }
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }

        private final class Split: NSObject {
            let offset: Int
            let target: NoteSpeakerLabels.Target
            init(_ offset: Int, _ target: NoteSpeakerLabels.Target) {
                self.offset = offset
                self.target = target
            }
        }

        private func splitItem(_ title: String, _ target: NoteSpeakerLabels.Target, _ offset: Int) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(split(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Split(offset, target)
            return item
        }

        @objc private func split(_ item: NSMenuItem) {
            guard let split = item.representedObject as? Split, let view else { return }
            // What was typed is saved first; spaces typed before the text
            // aren't part of it.
            let before = view.string.prefix { $0.isWhitespace }.utf16.count
            commit(isLeaving: true)
            let parent = parent
            DispatchQueue.main.async { parent?.onSplit(max(0, split.offset - before), split.target) }
        }
    }
}

/// A text view as tall as its text, for a list of turns.
private final class TurnTextView: CursorDeferringTextView {
    var makeMenu: ((NSMenu) -> Void)?
    var turn: (navigator: SpeakerTurnNavigator, id: UUID)?

    override func mouseDown(with event: NSEvent) {
        guard let turn else { return super.mouseDown(with: event) }
        if event.modifierFlags.contains(.shift) {
            // Within one turn, the text view extends its own selection.
            if !turn.navigator.extend(to: event, in: self) { super.mouseDown(with: event) }
            return
        }
        turn.navigator.track(self, of: turn.id, from: event) { super.mouseDown(with: event) }
    }

    override func selectAll(_ sender: Any?) {
        if turn?.navigator.selectAll() != true { super.selectAll(sender) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        SpeakerTurnNavigator.undoInWindow(event, from: self) || super.performKeyEquivalent(with: event)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard let storage = textStorage else { return 0 }
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let copy = NSTextStorage(attributedString: storage)
        copy.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let oneLine = NSLayoutManager().defaultLineHeight(for: QuillTypeStyle.transcript.nsFont)
        return ceil(max(layout.usedRect(for: container).height, oneLine))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // A right-click puts the cursor where it lands, unless it's on a
        // selection.
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        if let turn, let range = turn.navigator.selectedRange(in: turn.id), NSLocationInRange(index, range) {
            let menu = NSMenu()
            let item = NSMenuItem(
                title: localizedCatalogString("Copy"), action: #selector(SpeakerSelectionHost.copy(_:)), keyEquivalent: "")
            item.target = turn.navigator.host
            menu.addItem(item)
            return menu
        }
        if !NSLocationInRange(index, selectedRange()) { setSelectedRange(NSRange(location: index, length: 0)) }
        let menu = super.menu(for: event) ?? NSMenu()
        makeMenu?(menu)
        return menu
    }
}
