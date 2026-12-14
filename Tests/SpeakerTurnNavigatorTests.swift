import AppKit

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@main
@MainActor
struct SpeakerTurnNavigatorTests {
    static func main() {
        _ = NSApplication.shared
        testUpAndDown()
        testLongTurn()
        testEndOfWrappedLine()
        testLeftAndRight()
        testWholeTranscript()
        testTurnNotOnScreen()
        testTurnNotOnScreenAfterLeaving()
        testCursorMovedMeanwhile()
        testUndoInWindow()
        testSelectAllAndCopy()
        testShiftArrows()
        testDraggingOverTurns()
        testSelectionEnds()
        print("SpeakerTurnNavigatorTests passed")
    }

    @MainActor
    private final class List {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let navigator = SpeakerTurnNavigator()
        let host = SpeakerSelectionHost()
        let ids: [UUID]
        var views: [NSTextView] = []
        var painted: [Int: NSRange] = [:]

        init(_ texts: [String]) {
            window.isReleasedWhenClosed = false
            ids = texts.map { _ in UUID() }
            navigator.order = ids
            let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
            window.contentView = content
            content.addSubview(host)
            host.navigator = navigator
            navigator.host = host
            for (index, text) in texts.enumerated() {
                let view = NSTextView(frame: NSRect(x: 0, y: CGFloat(index) * 150, width: 300, height: 140))
                view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
                view.textContainerInset = .zero
                view.textContainer?.lineFragmentPadding = 0
                view.string = text
                content.addSubview(view)
                views.append(view)
                navigator.register(view, for: ids[index]) { [weak self] in self?.painted[index] = $0 }
            }
        }

        func expectSelection(_ ranges: [Int: NSRange], _ message: String) {
            precondition(window.firstResponder === host, "\(message): the selection has the keyboard")
            precondition(painted == ranges, "\(message): \(painted)")
        }

        func put(_ location: Int, in index: Int) {
            window.makeFirstResponder(views[index])
            views[index].setSelectedRange(NSRange(location: location, length: 0))
        }

        /// As the text view's delegate does.
        func press(_ command: Selector) {
            if window.firstResponder === host { return host.doCommand(by: command) }
            guard let view = window.firstResponder as? NSTextView, let index = views.firstIndex(of: view) else { return }
            if !navigator.handle(command, in: view, of: ids[index]) { view.doCommand(by: command) }
        }

        func expect(_ location: Int, in index: Int, _ message: String) {
            precondition(window.firstResponder === views[index], "\(message): another turn has the cursor")
            let selection = views[index].selectedRange()
            precondition(
                selection == NSRange(location: location, length: 0), "\(message): \(selection), not \(location)")
        }
    }

    private static let down = #selector(NSResponder.moveDown(_:))
    private static let up = #selector(NSResponder.moveUp(_:))
    private static let left = #selector(NSResponder.moveLeft(_:))
    private static let right = #selector(NSResponder.moveRight(_:))

    private static func testUpAndDown() {
        let list = List(["first synthetic turn", "short", "third synthetic turn"])
        list.put(12, in: 0)
        list.press(down)
        list.expect(5, in: 1, "Down goes to the next turn")
        list.press(down)
        list.expect(12, in: 2, "Down through a short turn keeps the column")
        list.press(up)
        list.press(up)
        list.expect(12, in: 0, "Up comes back the same way")
        list.press(up)
        precondition(list.window.firstResponder === list.views[0], "Up stays in the first turn")
    }

    private static func testLongTurn() {
        let long = Array(repeating: "words", count: 20).joined(separator: " ")
        let list = List([long, "next turn"])
        list.put(3, in: 0)
        list.press(down)
        precondition(list.window.firstResponder === list.views[0], "Down goes through a turn's own lines first")
        precondition(list.views[0].selectedRange().location > 3)
        var presses = 1
        while list.window.firstResponder === list.views[0], presses < 20 {
            list.press(down)
            presses += 1
        }
        precondition(presses > 2, "Every line of a long turn is stopped at")
        list.expect(3, in: 1, "Down leaves a long turn from its last line, in the same column")
        list.press(up)
        precondition(list.window.firstResponder === list.views[0])
        precondition(list.views[0].selectedRange().location > long.count - 40, "Up lands on the last line")
    }

    /// Where a line wraps, one place in the text is on two lines.
    private static func testEndOfWrappedLine() {
        let first = String(repeating: "a", count: 25)
        let list = List([first + " " + String(repeating: "b", count: 20), String(repeating: "c", count: 34), first + " " + String(repeating: "d", count: 20)])
        let wrap = 26
        list.put(0, in: 0)
        list.views[0].setSelectedRange(NSRange(location: wrap, length: 0), affinity: .upstream, stillSelecting: false)
        precondition(
            !list.navigator.handle(down, in: list.views[0], of: list.ids[0]),
            "Down from the first line's end stays in the turn")
        list.views[0].setSelectedRange(NSRange(location: wrap, length: 0), affinity: .downstream, stillSelecting: false)
        precondition(
            list.navigator.handle(down, in: list.views[0], of: list.ids[0]), "From the second line's start it leaves")
        // From a column past the wrapped line's end.
        list.put(34, in: 1)
        list.press(down)
        list.expect(wrap, in: 2, "Down lands on the first line")
        precondition(list.views[2].selectionAffinity == .upstream, "At that line's end, not the next one's start")
        list.press(up)
        precondition(list.window.firstResponder === list.views[1], "Up from there leaves the turn again")
    }

    private static func testLeftAndRight() {
        let list = List(["one", "둘째 말", "אחד"])
        list.put(2, in: 0)
        list.press(right)
        list.expect(3, in: 0, "Right moves within a turn")
        list.press(right)
        list.expect(0, in: 1, "Right at a turn's end goes to the next one's start")
        list.press(left)
        list.expect(3, in: 0, "Left at a turn's start goes to the one before")
        list.put(0, in: 2)
        list.press(right)
        list.expect(4, in: 1, "Right goes back from the start of a right-to-left turn")
        list.views[0].setSelectedRange(NSRange(location: 0, length: 3))
        precondition(
            !list.navigator.handle(right, in: list.views[0], of: list.ids[0]),
            "With text selected the text view collapses the selection itself")
    }

    private static func testWholeTranscript() {
        let list = List(["one", "two", "three"])
        list.put(1, in: 1)
        list.press(#selector(NSResponder.moveToEndOfDocument(_:)))
        list.expect(5, in: 2, "The transcript's end")
        list.press(#selector(NSResponder.moveToBeginningOfDocument(_:)))
        list.expect(0, in: 0, "The transcript's start")
    }

    private static let shiftDown = #selector(NSResponder.moveDownAndModifySelection(_:))
    private static let shiftUp = #selector(NSResponder.moveUpAndModifySelection(_:))
    private static let shiftLeft = #selector(NSResponder.moveLeftAndModifySelection(_:))
    private static let shiftRight = #selector(NSResponder.moveRightAndModifySelection(_:))

    private static func testSelectAllAndCopy() {
        let list = List(["one", "two", "three"])
        list.put(1, in: 1)
        precondition(list.navigator.selectAll())
        list.expectSelection(
            [0: NSRange(location: 0, length: 3), 1: NSRange(location: 0, length: 3), 2: NSRange(location: 0, length: 5)],
            "The whole transcript")
        let places = list.navigator.selectedPlaces!
        precondition(places.start == .init(turn: list.ids[0], offset: 0))
        precondition(places.end == .init(turn: list.ids[2], offset: 5))
        precondition(!List(["only one"]).navigator.selectAll(), "One turn selects itself")
    }

    private static func testShiftArrows() {
        let list = List(["first turn", "second", "third"])
        list.put(8, in: 0)
        list.press(shiftRight)
        precondition(list.views[0].selectedRange() == NSRange(location: 8, length: 1), "Within a turn it selects itself")
        list.press(shiftDown)
        list.expectSelection(
            [0: NSRange(location: 8, length: 2), 1: NSRange(location: 0, length: 6)], "Down into the next turn")
        precondition(list.views[0].selectedRange().length == 0, "Drawn once")
        list.press(shiftLeft)
        list.expectSelection(
            [0: NSRange(location: 8, length: 2), 1: NSRange(location: 0, length: 5)], "Back by one letter")
        list.press(shiftDown)
        list.press(#selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        list.expectSelection(
            [0: NSRange(location: 8, length: 2), 1: NSRange(location: 0, length: 6), 2: NSRange(location: 0, length: 5)],
            "To the transcript's end")
        list.press(shiftUp)
        list.press(shiftUp)
        precondition(list.window.firstResponder === list.views[0], "Back in the turn it started in")
        precondition(list.painted.isEmpty && list.views[0].selectedRange() == NSRange(location: 5, length: 3))
        // From there it goes on from the same place.
        list.press(shiftDown)
        list.expectSelection(
            [0: NSRange(location: 8, length: 2), 1: NSRange(location: 0, length: 5)], "The start stays")

        // Upwards, and with a selection that can shrink first.
        list.put(0, in: 2)
        list.press(shiftLeft)
        list.expectSelection([:], "Nothing yet between two turns")
        list.press(shiftLeft)
        list.expectSelection([1: NSRange(location: 5, length: 1)], "Left into the turn before")
        list.put(5, in: 0)
        for _ in 0..<5 { list.press(shiftRight) }
        list.press(shiftLeft)
        list.press(shiftRight)
        precondition(list.views[0].selectedRange() == NSRange(location: 5, length: 5))
    }

    private static func testDraggingOverTurns() {
        let list = List(["first turn", "second", "third"])
        func point(_ location: Int, in index: Int) -> NSPoint {
            let caret = SpeakerTurnNavigator.caret(at: location, in: list.views[index])
            return list.views[index].convert(NSPoint(x: caret.minX, y: caret.midY), to: nil)
        }
        let navigator = list.navigator
        let anchor = SpeakerTextPlace(turn: list.ids[1], offset: 2)
        precondition(navigator.place(at: point(2, in: 1), in: list.window) == anchor)
        navigator.drag(from: anchor, to: point(3, in: 2), in: list.window)
        precondition(list.painted == [1: NSRange(location: 2, length: 4), 2: NSRange(location: 0, length: 3)])
        navigator.drag(from: anchor, to: point(6, in: 0), in: list.window)
        precondition(list.painted == [0: NSRange(location: 6, length: 4), 1: NSRange(location: 0, length: 2)])
        navigator.drag(from: anchor, to: point(4, in: 1), in: list.window)
        precondition(list.painted.isEmpty, "In its own turn the text view selects")
        precondition(navigator.place(at: NSPoint(x: 10, y: 5_000), in: list.window) == .init(turn: list.ids[0], offset: 0))
        precondition(navigator.place(at: NSPoint(x: 10, y: -50), in: list.window) == .init(turn: list.ids[2], offset: 5))
    }

    private static func testSelectionEnds() {
        let list = List(["one", "two", "three"])
        list.put(1, in: 1)
        _ = list.navigator.selectAll()
        list.press(left)
        list.expect(0, in: 0, "Left goes to the selection's start")
        precondition(list.painted.isEmpty)
        _ = list.navigator.selectAll()
        list.press(right)
        list.expect(5, in: 2, "Right goes to its end")
        _ = list.navigator.selectAll()
        list.press(#selector(NSResponder.cancelOperation(_:)))
        list.expect(5, in: 2, "Escape keeps the cursor's place")
        _ = list.navigator.selectAll()
        list.put(1, in: 1)
        precondition(list.painted.isEmpty && list.navigator.selection == nil, "Another place takes the keyboard")
        precondition(!list.host.acceptsFirstResponder)

        // Shift-click: what was selected stays, whichever way it goes.
        list.navigator.left = (list.ids[1], NSRange(location: 1, length: 2), 0)
        precondition(list.navigator.extend(to: .init(turn: list.ids[0], offset: 2), in: list.views[0]))
        list.expectSelection([0: NSRange(location: 2, length: 1), 1: NSRange(location: 0, length: 3)], "Upwards")
        list.navigator.left = (list.ids[1], NSRange(location: 1, length: 2), 0)
        precondition(list.navigator.extend(to: .init(turn: list.ids[2], offset: 2), in: list.views[2]))
        list.expectSelection([1: NSRange(location: 1, length: 2), 2: NSRange(location: 0, length: 2)], "Downwards")
        // Back in the turn a selection over several started in.
        list.put(0, in: 2)
        list.navigator.left = (list.ids[2], NSRange(location: 1, length: 0), 0)
        precondition(list.navigator.extend(to: .init(turn: list.ids[2], offset: 4), in: list.views[2]))
        precondition(list.views[2].selectedRange() == NSRange(location: 1, length: 3) && list.painted.isEmpty)
        _ = list.navigator.selectAll()
        list.navigator.order.removeLast()
        precondition(list.navigator.selectedPlaces == nil, "Its last turn is gone")
    }

    private static func testTurnNotOnScreen() {
        let list = List(["one", "two"])
        let hidden = UUID()
        list.navigator.order.append(hidden)
        var revealed: UUID?
        list.navigator.reveal = { revealed = $0 }
        list.put(1, in: 1)
        list.press(down)
        precondition(revealed == hidden, "A turn the list hasn't made is scrolled to")
        let view = NSTextView(frame: NSRect(x: 0, y: 450, width: 300, height: 100))
        view.string = "three"
        list.window.contentView?.addSubview(view)
        list.navigator.register(view, for: hidden)
        runMainQueue()
        precondition(list.window.firstResponder === view, "Then it gets the cursor")
    }

    /// Everything already waiting on the main queue, however slow the machine.
    private static func runMainQueue() {
        var isDone = false
        DispatchQueue.main.async { isDone = true }
        while !isDone { CFRunLoopRunInMode(.defaultMode, 0.01, false) }
    }

    private final class OwnUndo: NSObject, NSTextViewDelegate {
        let manager = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { manager }
    }

    private static func testUndoInWindow() {
        let list = List(["one", "two"])
        let own = OwnUndo(), target = NSObject()
        own.manager.groupsByEvent = false
        for view in list.views {
            view.allowsUndo = true
            view.delegate = own
        }
        list.put(0, in: 1)
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags = .command, code: UInt16 = 6) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: list.window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        var undone = 0
        func register() { list.window.undoManager!.registerUndo(withTarget: target) { _ in undone += 1 } }
        precondition(!SpeakerTurnNavigator.undoInWindow(key("z"), from: list.views[1]), "nothing to undo")
        register()
        precondition(!SpeakerTurnNavigator.undoInWindow(key("z"), from: list.views[0]), "only the turn with the cursor")
        precondition(!SpeakerTurnNavigator.undoInWindow(key("z", [.command, .shift]), from: list.views[1]), "not Redo")
        precondition(!SpeakerTurnNavigator.undoInWindow(key("a", code: 0), from: list.views[1]))
        precondition(SpeakerTurnNavigator.undoInWindow(key("z"), from: list.views[1]) && undone == 1)
        register()
        precondition(SpeakerTurnNavigator.undoInWindow(key("ㅋ"), from: list.views[1]) && undone == 2, "a Korean layout")
        // Typing in the turn is undone first.
        register()
        own.manager.beginUndoGrouping()
        own.manager.registerUndo(withTarget: target) { _ in }
        own.manager.endUndoGrouping()
        precondition(!SpeakerTurnNavigator.undoInWindow(key("z"), from: list.views[1]) && undone == 2)
    }

    private static func testCursorMovedMeanwhile() {
        let list = List(["one", "two words"])
        let hidden = UUID()
        list.navigator.order.append(hidden)
        list.put(1, in: 1)
        list.press(down)
        // Clicked elsewhere in the same turn.
        list.put(5, in: 1)
        let view = NSTextView(frame: NSRect(x: 0, y: 450, width: 300, height: 100))
        list.window.contentView?.addSubview(view)
        list.navigator.register(view, for: hidden)
        runMainQueue()
        list.expect(5, in: 1, "A new place for the cursor wins")
    }

    private static func testTurnNotOnScreenAfterLeaving() {
        let list = List(["one", "two"])
        let hidden = UUID()
        list.navigator.order.append(hidden)
        list.put(1, in: 1)
        list.press(down)
        let title = NSTextView(frame: NSRect(x: 0, y: 560, width: 300, height: 30))
        list.window.contentView?.addSubview(title)
        list.window.makeFirstResponder(title)
        let view = NSTextView(frame: NSRect(x: 0, y: 450, width: 300, height: 100))
        list.window.contentView?.addSubview(view)
        list.navigator.register(view, for: hidden)
        runMainQueue()
        precondition(list.window.firstResponder === title, "Typing elsewhere keeps the cursor")
    }
}
