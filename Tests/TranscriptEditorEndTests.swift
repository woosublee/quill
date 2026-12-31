import AppKit
import SwiftUI

/// A long transcript scrolls until its last line is above the floating
/// toolbar, and the room for that isn't text someone could delete.
@MainActor
enum TranscriptEditorEndTests {
    private static let toolbar: CGFloat = 68

    static func main() throws {
        let sentence = "합성 문장입니다. 내일 오후 세 시에 전시 준비 회의를 하고 포스터는 금요일까지 보내기로 했어요. "
        for text in [
            // Many lines: their height was guessed too short.
            (0..<800).map { "\($0) \(sentence)" }.joined(separator: "\n"),
            String(repeating: sentence, count: 200)
        ] {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 600),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: NoteTextView(text: text, bottomInset: toolbar))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            guard let scrollView = find(in: host), let textView = scrollView.documentView as? NSTextView,
                  let layoutManager = textView.layoutManager, let container = textView.textContainer else {
                throw Failure("no transcript editor")
            }
            guard textView.string == text else { throw Failure("the editor holds something besides the transcript") }

            // The layout goes on by itself, without anyone scrolling.
            let deadline = Date().addingTimeInterval(20)
            var height: CGFloat = 0
            repeat {
                height = textView.frame.height
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            } while (textView.frame.height != height || layoutManager.firstUnlaidCharacterIndex() < (text as NSString).length)
                && Date() < deadline
            height = textView.frame.height

            let clip = scrollView.contentView
            clip.scroll(to: clip.constrainBoundsRect(
                NSRect(origin: NSPoint(x: 0, y: height * 2), size: clip.bounds.size)
            ).origin)
            let glyphs = layoutManager.glyphRange(for: container)
            let lastLine = layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let end = lastLine.maxY + textView.textContainerOrigin.y
            guard textView.frame.height == height else { throw Failure("the height was only guessed") }
            guard end <= clip.bounds.maxY - toolbar else {
                throw Failure("the last line ends \(clip.bounds.maxY - end) above the bottom")
            }
            window.close()
        }
        try testOpensAtAQuote(sentence)
        print("TranscriptEditorEndTests passed")
    }

    /// "View source" makes the editor with the quote already set, before it has
    /// a size.
    private static func testOpensAtAQuote(_ sentence: String) throws {
        let quote = "Point 300 "
        for separator in ["\n", " "] {
            let text = (0..<800).map { "Point \($0) \(sentence)" }.joined(separator: separator)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 600),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: NoteTextView(text: text, bottomInset: toolbar, highlightedSourceQuote: quote))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let scrollView = find(in: host), let textView = scrollView.documentView as? NSTextView,
                  let layoutManager = textView.layoutManager, let container = textView.textContainer else {
                throw Failure("no transcript editor")
            }
            let glyphs = layoutManager.glyphRange(
                forCharacterRange: (text as NSString).range(of: quote), actualCharacterRange: nil
            )
            let line = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            let y = line.midY + textView.textContainerOrigin.y - scrollView.contentView.bounds.minY
            guard y > 0, y < 600 - toolbar else { throw Failure("the quote is \(y) from the top") }
            window.close()
        }
    }

    private static func find(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
