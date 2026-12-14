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
        print("SpeakerTurnNavigatorTests passed")
    }

    @MainActor
    private final class List {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let navigator = SpeakerTurnNavigator()
        let ids: [UUID]
        var views: [NSTextView] = []

        init(_ texts: [String]) {
            window.isReleasedWhenClosed = false
            ids = texts.map { _ in UUID() }
            navigator.order = ids
            let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
            window.contentView = content
            for (index, text) in texts.enumerated() {
                let view = NSTextView(frame: NSRect(x: 0, y: CGFloat(index) * 150, width: 300, height: 140))
                view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
                view.textContainerInset = .zero
                view.textContainer?.lineFragmentPadding = 0
                view.string = text
                content.addSubview(view)
                views.append(view)
                navigator.register(view, for: ids[index])
            }
        }

        func put(_ location: Int, in index: Int) {
            window.makeFirstResponder(views[index])
            views[index].setSelectedRange(NSRange(location: location, length: 0))
        }

        /// As the text view's delegate does.
        func press(_ command: Selector) {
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
