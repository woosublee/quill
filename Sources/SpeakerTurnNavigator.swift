import AppKit

/// Moves the cursor between turns with the keyboard (#190). Each turn is its
/// own text view, so at the edge of one the arrow keys would stop.
@MainActor
final class SpeakerTurnNavigator {
    /// The turns as they're shown, top to bottom.
    var order: [UUID] = []
    /// Scrolls to a turn that isn't on screen, so the list makes its view.
    var reveal: ((UUID) -> Void)?
    /// What covers the top and bottom of the list, kept clear of the cursor.
    var coveredTop: CGFloat = 0
    var coveredBottom: CGFloat = 0

    /// What's selected over several turns (`SpeakerTurnSelection.swift`).
    var selection: (anchor: SpeakerTextPlace, head: SpeakerTextPlace)?
    /// The end of a turn's own selection that stays while Shift extends it.
    var extendedFrom: SpeakerTextPlace?
    /// Where the cursor was before a click, by the click's number.
    var left: (anchor: SpeakerTextPlace, event: Int)?
    /// Has the keyboard while a selection runs over several turns.
    weak var host: SpeakerSelectionHost?
    /// How long a turn's text is, also for one that has no view.
    var textLength: ((UUID) -> Int)?
    /// What Copy puts on the clipboard.
    var copiedText: ((_ start: SpeakerTextPlace, _ end: SpeakerTextPlace) -> String)?

    enum Place {
        case start, end, offset(Int)
        case firstLine(x: CGFloat), lastLine(x: CGFloat)
    }

    struct WeakView {
        weak var view: NSTextView?
        /// Draws the turn's part of a selection over several turns.
        var paint: ((NSRange?) -> Void)?
    }

    var views: [UUID: WeakView] = [:]
    var pending: (id: UUID, place: Place, from: WeakView, selection: NSRange, at: Date)?
    /// Where the last move up or down landed, so going on through a short
    /// line keeps the column it started from.
    var column: (id: UUID, location: Int, x: CGFloat)?

    func register(_ view: NSTextView, for id: UUID, paint: ((NSRange?) -> Void)? = nil) {
        views = views.filter { $0.value.view != nil }
        views[id] = WeakView(view: view, paint: paint)
        paint?(selectedRange(in: id))
        guard pending?.id == id else { return }
        // Once the list has placed it.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, let window = view.window, let pending, pending.id == id else { return }
            // Not once the person went on to something else.
            let isStillThere = window.firstResponder === window || window.firstResponder === pending.from.view
            let hasMoved = pending.from.view.map { $0.selectedRange() != pending.selection } ?? false
            guard isStillThere, !hasMoved, -pending.at.timeIntervalSinceNow < 1 else { return self.pending = nil }
            land(in: view, id, pending.place)
        }
    }

    /// Runs a cursor command that leaves the turn. False when the text view
    /// should do it itself.
    func handle(_ command: Selector, in view: NSTextView, of id: UUID) -> Bool {
        pending = nil
        guard !view.hasMarkedText(), let index = order.firstIndex(of: id) else { return false }
        if extend(command, in: view, of: id) { return true }
        let selection = view.selectedRange()
        let length = (view.string as NSString).length
        let isAtStart = selection.length == 0 && selection.location == 0
        let isAtEnd = selection.length == 0 && selection.location == length
        let next = index + 1 < order.count ? order[index + 1] : nil
        let previous = index > 0 ? order[index - 1] : nil
        let isRightToLeft = Self.isRightToLeft(view.string)

        switch command {
        case #selector(NSResponder.moveDown(_:)):
            let caret = Self.caret(
                at: NSMaxRange(selection), endsLine: selection.length > 0 || view.selectionAffinity == .upstream,
                in: view)
            guard let next, caret.midY >= Self.caret(at: length, in: view).minY else { return false }
            go(to: next, .firstLine(x: x(of: caret, at: selection, in: id)), from: view)
        case #selector(NSResponder.moveUp(_:)):
            let caret = Self.caret(
                at: selection.location, endsLine: selection.length == 0 && view.selectionAffinity == .upstream, in: view)
            guard let previous, caret.midY <= Self.caret(at: 0, in: view).maxY else { return false }
            go(to: previous, .lastLine(x: x(of: caret, at: selection, in: id)), from: view)
        case #selector(NSResponder.moveForward(_:)), #selector(NSResponder.moveWordForward(_:)):
            guard let next, isAtEnd else { return false }
            go(to: next, .start, from: view)
        case #selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveWordBackward(_:)):
            guard let previous, isAtStart else { return false }
            go(to: previous, .end, from: view)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveWordRight(_:)):
            return handle(
                isRightToLeft ? #selector(NSResponder.moveBackward(_:)) : #selector(NSResponder.moveForward(_:)),
                in: view, of: id)
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveWordLeft(_:)):
            return handle(
                isRightToLeft ? #selector(NSResponder.moveForward(_:)) : #selector(NSResponder.moveBackward(_:)),
                in: view, of: id)
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            guard let last = order.last, last != id else { return false }
            go(to: last, .end, from: view)
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            guard let first = order.first, first != id else { return false }
            go(to: first, .start, from: view)
        default:
            return false
        }
        return true
    }

    /// ⌘Z in a turn with nothing of its own to undo: the window's steps, such
    /// as a corrected speaker or a turn cleared before. Each turn keeps its
    /// typing apart, so AppKit would stop there. Returns false to leave the
    /// key to AppKit.
    static func undoInWindow(_ event: NSEvent, from view: NSTextView) -> Bool {
        // The key itself with a layout that doesn't type Latin letters.
        let isZ = event.charactersIgnoringModifiers?.lowercased() == "z" || event.characters?.lowercased() == "z"
            || (event.keyCode == 6 && event.charactersIgnoringModifiers?.first?.isASCII != true)
        guard isZ, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command,
              let window = view.window, window.firstResponder === view, !view.hasMarkedText(),
              view.undoManager?.canUndo != true, let shared = window.undoManager, shared.canUndo else { return false }
        shared.undo()
        return true
    }

    private func x(of caret: NSRect, at selection: NSRange, in id: UUID) -> CGFloat {
        if let column, column.id == id, selection == NSRange(location: column.location, length: 0) { return column.x }
        return caret.minX
    }

    private func go(to id: UUID, _ place: Place, from origin: NSTextView) {
        if let view = views[id]?.view, view.window != nil {
            land(in: view, id, place)
        } else {
            pending = (id, place, WeakView(view: origin), origin.selectedRange(), Date())
            reveal?(id)
        }
    }

    func land(in view: NSTextView, _ id: UUID, _ place: Place) {
        pending = nil
        column = nil
        guard view.window?.makeFirstResponder(view) == true else { return }
        let length = (view.string as NSString).length
        let location: Int
        switch place {
        case .start: location = 0
        case .end: location = length
        case .offset(let offset): location = min(offset, length)
        case .firstLine(let x): location = Self.location(x: x, onLineAt: 0, in: view)
        case .lastLine(let x): location = Self.location(x: x, onLineAt: length, in: view)
        }
        // Where a line wraps, the same place in the text is also the next
        // line's start.
        let line = switch place {
        case .start, .firstLine: Self.caret(at: 0, in: view)
        case .end, .lastLine: Self.caret(at: length, in: view)
        case .offset: Self.caret(at: location, in: view)
        }
        let endsLine = location > 0 && Self.caret(at: location, in: view).midY > line.maxY
        view.setSelectedRange(
            NSRange(location: location, length: 0), affinity: endsLine ? .upstream : .downstream, stillSelecting: false)
        switch place {
        case .firstLine(let x), .lastLine(let x): column = (id, location, x)
        case .start, .end, .offset: break
        }
        showCaret(at: location, endsLine: endsLine, in: view)
    }

    func showCaret(at location: Int, endsLine: Bool, in view: NSTextView) {
        guard let document = view.enclosingScrollView?.documentView else { return }
        var rect = document.convert(Self.caret(at: location, endsLine: endsLine, in: view), from: view)
        let (above, below) = document.isFlipped ? (coveredTop, coveredBottom) : (coveredBottom, coveredTop)
        rect.origin.y -= above
        rect.size.height += above + below
        document.scrollToVisible(rect.intersection(document.bounds))
    }

    static func location(x: CGFloat, onLineAt location: Int, in view: NSTextView) -> Int {
        let line = caret(at: location, in: view)
        return min(
            view.characterIndexForInsertion(at: NSPoint(x: x, y: line.midY)), (view.string as NSString).length)
    }

    /// The cursor's place in the view's own coordinates. `endsLine` when it's
    /// after the character before it, at the end of a wrapped line.
    static func caret(at location: Int, endsLine: Bool = false, in view: NSTextView) -> NSRect {
        guard let window = view.window else { return .zero }
        let range = endsLine && location > 0
            ? (view.string as NSString).rangeOfComposedCharacterSequence(at: location - 1)
            : NSRange(location: location, length: 0)
        let rect = view.convert(
            window.convertFromScreen(view.firstRect(forCharacterRange: range, actualRange: nil)), from: nil)
        return range.length > 0 ? NSRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height) : rect
    }

    /// By the first letter that has a direction.
    static func isRightToLeft(_ text: String) -> Bool {
        guard let letter = text.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else { return false }
        return (0x0590...0x08FF).contains(letter.value) || (0xFB1D...0xFEFC).contains(letter.value)
    }
}
