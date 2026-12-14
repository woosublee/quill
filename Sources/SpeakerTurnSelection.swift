import AppKit

/// A place in a turn's text, in UTF-16.
struct SpeakerTextPlace: Equatable {
    var turn: UUID
    var offset: Int
}

/// A selection that runs over several turns (#967). Each turn is its own text
/// view and can only select within itself, so this keeps where the selection
/// starts and ends and has each turn draw its part. While there is one, a
/// view behind the list (`SpeakerSelectionHost`) has the keyboard.
extension SpeakerTurnNavigator {
    /// The selection top to bottom. Nil when there is none, or when one of its
    /// turns is gone.
    var selectedPlaces: (start: SpeakerTextPlace, end: SpeakerTextPlace)? {
        guard let selection,
              let from = order.firstIndex(of: selection.anchor.turn),
              let to = order.firstIndex(of: selection.head.turn) else { return nil }
        let isForward = from == to ? selection.anchor.offset <= selection.head.offset : from < to
        return isForward ? (selection.anchor, selection.head) : (selection.head, selection.anchor)
    }

    /// What's selected of a turn, or nil.
    func selectedRange(in id: UUID) -> NSRange? {
        guard let (start, end) = selectedPlaces, let index = order.firstIndex(of: id),
              let first = order.firstIndex(of: start.turn), let last = order.firstIndex(of: end.turn),
              (first...last).contains(index) else { return nil }
        let length = length(of: id)
        let from = index == first ? min(start.offset, length) : 0
        let to = index == last ? min(end.offset, length) : length
        return to > from ? NSRange(location: from, length: to - from) : nil
    }

    /// Selects from `anchor` to `head` and takes the keyboard from the turns.
    func select(from anchor: SpeakerTextPlace, to head: SpeakerTextPlace) {
        guard let host, let window = host.window else { return }
        pending = nil
        column = nil
        selection = (anchor, head)
        // What was typed is saved as the turn gives up the keyboard, and the
        // selection stays if nothing else takes it.
        guard window.firstResponder === host || window.makeFirstResponder(host) else { return clearSelection() }
        for (_, entry) in views {
            guard let view = entry.view, view.selectedRange().length > 0 else { continue }
            view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 0))
        }
        paint()
    }

    func clearSelection() {
        guard selection != nil else { return }
        selection = nil
        paint()
    }

    /// The whole transcript. False when its one turn can select itself.
    func selectAll() -> Bool {
        guard order.count > 1, host != nil, let first = order.first, let last = order.last else { return false }
        select(from: .init(turn: first, offset: 0), to: .init(turn: last, offset: length(of: last)))
        return true
    }

    func paint() {
        for (id, entry) in views where entry.view != nil { entry.paint?(selectedRange(in: id)) }
    }

    func length(of id: UUID) -> Int {
        views[id]?.view.map { ($0.string as NSString).length } ?? textLength?(id) ?? 0
    }

    // MARK: The keyboard

    /// Shift with a cursor command: what the command is without it.
    private static let extending: [Selector: Selector] = [
        #selector(NSResponder.moveUpAndModifySelection(_:)): #selector(NSResponder.moveUp(_:)),
        #selector(NSResponder.moveDownAndModifySelection(_:)): #selector(NSResponder.moveDown(_:)),
        #selector(NSResponder.moveLeftAndModifySelection(_:)): #selector(NSResponder.moveLeft(_:)),
        #selector(NSResponder.moveRightAndModifySelection(_:)): #selector(NSResponder.moveRight(_:)),
        #selector(NSResponder.moveForwardAndModifySelection(_:)): #selector(NSResponder.moveForward(_:)),
        #selector(NSResponder.moveBackwardAndModifySelection(_:)): #selector(NSResponder.moveBackward(_:)),
        #selector(NSResponder.moveWordLeftAndModifySelection(_:)): #selector(NSResponder.moveWordLeft(_:)),
        #selector(NSResponder.moveWordRightAndModifySelection(_:)): #selector(NSResponder.moveWordRight(_:)),
        #selector(NSResponder.moveWordForwardAndModifySelection(_:)): #selector(NSResponder.moveWordForward(_:)),
        #selector(NSResponder.moveWordBackwardAndModifySelection(_:)): #selector(NSResponder.moveWordBackward(_:)),
        #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)):
            #selector(NSResponder.moveToEndOfDocument(_:)),
        #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)):
            #selector(NSResponder.moveToBeginningOfDocument(_:)),
        #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)): #selector(NSResponder.moveToLeftEndOfLine(_:)),
        #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)):
            #selector(NSResponder.moveToRightEndOfLine(_:)),
        #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)):
            #selector(NSResponder.moveToBeginningOfLine(_:)),
        #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)): #selector(NSResponder.moveToEndOfLine(_:)),
        #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)):
            #selector(NSResponder.moveToBeginningOfParagraph(_:)),
        #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)):
            #selector(NSResponder.moveToEndOfParagraph(_:)),
        // One paragraph is at most one turn: the cursor goes on by lines.
        #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)): #selector(NSResponder.moveDown(_:)),
        #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)): #selector(NSResponder.moveUp(_:))
    ]

    private static let backward: Set<Selector> = [
        #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveLeft(_:)),
        #selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveWordLeft(_:)),
        #selector(NSResponder.moveWordBackward(_:)), #selector(NSResponder.moveToBeginningOfDocument(_:)),
        #selector(NSResponder.moveToLeftEndOfLine(_:)), #selector(NSResponder.moveToBeginningOfLine(_:)),
        #selector(NSResponder.moveToBeginningOfParagraph(_:))
    ]

    /// Extends a turn's own selection into the next one. False while it stays
    /// in the turn, which then does it itself.
    func extend(_ command: Selector, in view: NSTextView, of id: UUID) -> Bool {
        guard let move = Self.extending[command], host != nil else {
            extendedFrom = nil
            return false
        }
        // Which end moves: the one that moved before, or for a selection made
        // otherwise, the one the command goes towards.
        let selected = view.selectedRange()
        var anchor = Self.backward.contains(move) ? NSMaxRange(selected) : selected.location
        if let extendedFrom, extendedFrom.turn == id,
           [selected.location, NSMaxRange(selected)].contains(extendedFrom.offset) {
            anchor = extendedFrom.offset
        }
        let start = SpeakerTextPlace(turn: id, offset: anchor)
        extendedFrom = start
        let head = SpeakerTextPlace(
            turn: id, offset: anchor == selected.location ? NSMaxRange(selected) : selected.location)
        guard let next = leaving(head, move), next.turn != id else { return false }
        select(from: start, to: next)
        show(next)
        return true
    }

    /// A command while a selection runs over several turns.
    func handleInSelection(_ command: Selector) -> Bool {
        guard let selection, let (start, end) = selectedPlaces else { return false }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            put(selection.head)
            return true
        }
        if let move = Self.extending[command] {
            let head = leaving(selection.head, move) ?? moved(selection.head, move)
            if head.turn == selection.anchor.turn, let view = views[head.turn]?.view {
                // Back in the turn it started in, which selects for itself.
                let from = min(head.offset, selection.anchor.offset), to = max(head.offset, selection.anchor.offset)
                clearSelection()
                guard view.window?.makeFirstResponder(view) == true else { return true }
                view.setSelectedRange(NSRange(location: from, length: to - from))
                extendedFrom = selection.anchor
            } else {
                select(from: selection.anchor, to: head)
            }
            show(head)
            return true
        }
        guard Self.extending.values.contains(command) else { return false }
        switch command {
        case #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.moveToEndOfDocument(_:)):
            put(leaving(selection.head, command) ?? moved(selection.head, command))
        default:
            put(Self.backward.contains(command) ? start : end)
        }
        return true
    }

    /// Ends the selection with the cursor at `place`.
    private func put(_ place: SpeakerTextPlace) {
        clearSelection()
        guard let host else { return }
        if let view = views[place.turn]?.view, view.window != nil {
            land(in: view, place.turn, .offset(place.offset))
        } else {
            pending = (place.turn, .offset(place.offset), WeakView(view: nil), NSRange(), Date())
            host.window?.makeFirstResponder(nil)
            reveal?(place.turn)
        }
    }

    private func show(_ place: SpeakerTextPlace) {
        if let view = views[place.turn]?.view, view.window != nil {
            showCaret(at: min(place.offset, length(of: place.turn)), endsLine: false, in: view)
        } else {
            reveal?(place.turn)
        }
    }

    /// Where a command takes the cursor when it leaves the turn, or nil when
    /// it stays.
    private func leaving(_ place: SpeakerTextPlace, _ command: Selector) -> SpeakerTextPlace? {
        guard let index = order.firstIndex(of: place.turn), let first = order.first, let last = order.last
        else { return nil }
        let next = index + 1 < order.count ? order[index + 1] : nil
        let previous = index > 0 ? order[index - 1] : nil
        let length = length(of: place.turn)
        // A turn scrolled away has no view to measure: it's passed as a whole.
        let view = views[place.turn]?.view.flatMap { $0.window == nil ? nil : $0 }
        let caret = view.map { Self.caret(at: min(place.offset, length), in: $0) }
        switch command {
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            return .init(turn: last, offset: self.length(of: last))
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            return .init(turn: first, offset: 0)
        case #selector(NSResponder.moveDown(_:)):
            guard let next else { return nil }
            if let view, let caret, caret.midY < Self.caret(at: length, in: view).minY { return nil }
            return .init(turn: next, offset: landing(x: caret?.minX, in: next, atStart: true))
        case #selector(NSResponder.moveUp(_:)):
            guard let previous else { return nil }
            if let view, let caret, caret.midY > Self.caret(at: 0, in: view).maxY { return nil }
            return .init(turn: previous, offset: landing(x: caret?.minX, in: previous, atStart: false))
        case #selector(NSResponder.moveForward(_:)), #selector(NSResponder.moveWordForward(_:)):
            guard let next, view == nil || place.offset >= length else { return nil }
            return .init(turn: next, offset: 0)
        case #selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveWordBackward(_:)):
            guard let previous, view == nil || place.offset == 0 else { return nil }
            return .init(turn: previous, offset: self.length(of: previous))
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveWordRight(_:)):
            let isRightToLeft = view.map { Self.isRightToLeft($0.string) } ?? false
            return leaving(place, isRightToLeft
                ? #selector(NSResponder.moveBackward(_:)) : #selector(NSResponder.moveForward(_:)))
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveWordLeft(_:)):
            let isRightToLeft = view.map { Self.isRightToLeft($0.string) } ?? false
            return leaving(place, isRightToLeft
                ? #selector(NSResponder.moveForward(_:)) : #selector(NSResponder.moveBackward(_:)))
        default:
            return nil
        }
    }

    private func landing(x: CGFloat?, in id: UUID, atStart: Bool) -> Int {
        let length = length(of: id)
        guard let x, let view = views[id]?.view, view.window != nil else { return atStart ? 0 : length }
        return Self.location(x: x, onLineAt: atStart ? 0 : length, in: view)
    }

    /// Where the turn's own text view takes the cursor.
    private func moved(_ place: SpeakerTextPlace, _ command: Selector) -> SpeakerTextPlace {
        guard let view = views[place.turn]?.view, view.window != nil else { return place }
        let length = length(of: place.turn)
        view.setSelectedRange(NSRange(location: min(place.offset, length), length: 0))
        view.perform(command, with: nil)
        return .init(turn: place.turn, offset: view.selectedRange().location)
    }

    // MARK: The mouse

    /// The text nearest to a point in the window, among the turns on screen.
    func place(at point: NSPoint, in window: NSWindow) -> SpeakerTextPlace? {
        var nearest: SpeakerTextPlace?
        for id in order {
            guard let view = views[id]?.view, view.window === window else { continue }
            let frame = view.convert(view.bounds, to: nil)
            if point.y > frame.maxY { return nearest ?? .init(turn: id, offset: 0) }
            let length = length(of: id)
            let local = view.convert(point, from: nil)
            nearest = .init(turn: id, offset: point.y < frame.minY
                ? length : min(view.characterIndexForInsertion(at: local), length))
        }
        return nearest
    }

    /// While the button is down the turn runs its own tracking, so a timer
    /// follows the mouse into the other turns.
    func track(_ view: NSTextView, of id: UUID, from event: NSEvent, _ run: () -> Void) {
        clearSelection()
        extendedFrom = nil
        guard let window = view.window, host != nil else { return run() }
        let anchor = SpeakerTextPlace(
            turn: id, offset: view.characterIndexForInsertion(at: view.convert(event.locationInWindow, from: nil)))
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.drag(from: anchor, to: window.mouseLocationOutsideOfEventStream, in: window)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        run()
        timer.invalidate()
        if let selection { select(from: selection.anchor, to: selection.head) }
    }

    func drag(from anchor: SpeakerTextPlace, to point: NSPoint, in window: NSWindow) {
        guard let head = place(at: point, in: window), head != selection?.head else { return }
        if head.turn == anchor.turn { return clearSelection() }
        selection = (anchor, head)
        paint()
    }

    /// A click with Shift in another turn than the one with the cursor, or
    /// with a selection over several turns.
    func extend(to event: NSEvent, in view: NSTextView) -> Bool {
        guard let left, left.event == event.eventNumber, let window = view.window,
              let head = place(at: event.locationInWindow, in: window) else { return false }
        return extend(to: head, in: view)
    }

    func extend(to head: SpeakerTextPlace, in view: NSTextView) -> Bool {
        guard let left, let from = order.firstIndex(of: left.turn), let to = order.firstIndex(of: head.turn)
        else { return false }
        self.left = nil
        if from == to {
            view.setSelectedRange(NSRange(
                location: min(left.range.location, head.offset), length: abs(left.range.location - head.offset)))
            extendedFrom = .init(turn: left.turn, offset: left.range.location)
        } else {
            // What was selected stays selected.
            let anchor = from < to ? left.range.location : NSMaxRange(left.range)
            select(from: .init(turn: left.turn, offset: anchor), to: head)
        }
        return true
    }

    /// A turn, or the selection, gives up the keyboard: a click with Shift
    /// goes on from where it was.
    func leaves(_ turn: UUID, _ range: NSRange) {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown else { return left = nil }
        left = (turn, range, event.eventNumber)
    }
}

/// Has the keyboard while a selection runs over several turns, so it can be
/// copied and extended even when its turns are scrolled away.
final class SpeakerSelectionHost: NSView, NSMenuItemValidation {
    weak var navigator: SpeakerTurnNavigator?

    override var acceptsFirstResponder: Bool { navigator?.selection != nil }
    override var canBecomeKeyView: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resignFirstResponder() -> Bool {
        if let anchor = navigator?.selection?.anchor {
            navigator?.leaves(anchor.turn, NSRange(location: anchor.offset, length: 0))
        }
        navigator?.clearSelection()
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }

    override func doCommand(by selector: Selector) {
        if navigator?.handleInSelection(selector) != true { NSSound.beep() }
    }

    /// Typing doesn't replace what several people said.
    override func insertText(_ insertString: Any) { NSSound.beep() }

    override func selectAll(_ sender: Any?) { _ = navigator?.selectAll() }

    @objc func copy(_ sender: Any?) {
        guard let navigator, let (start, end) = navigator.selectedPlaces,
              let text = navigator.copiedText?(start, end), !text.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(copy(_:)) || navigator?.selectedPlaces != nil
    }
}
