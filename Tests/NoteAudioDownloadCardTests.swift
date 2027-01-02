import AppKit
import QuillNoteUI
import SwiftUI

/// The audio card of a recording that isn't on this device, shared with the
/// iPhone app: its size, and what is dimmed while it can't be downloaded.
@main
struct NoteAudioDownloadCardTests {
    @MainActor
    static func main() {
        testTheCardKeepsItsHeight()
        testEachAppDimsItsOwnPart()
        testADownloadIsNeverDimmed()
        print("NoteAudioDownloadCardTests passed")
    }

    @MainActor
    static func image(
        progress: Double? = nil, isEnabled: Bool = true, dimming: NoteAudioDownloadCard<Text>.Dimming = .card
    ) -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: NoteAudioDownloadCard(
            progress: progress, isEnabled: isEnabled, dimming: dimming,
            downloadLabel: Text(verbatim: "Download"), stopLabel: Text(verbatim: "Stop"),
            onDownload: {}, onCancel: {}
        ) {
            Text(verbatim: "██")
        }.frame(width: 400))
        renderer.scale = 2
        guard let image = renderer.cgImage else { preconditionFailure("the card draws") }
        return NSBitmapImageRep(cgImage: image)
    }

    /// The most opaque pixel in the columns `x`, in points.
    static func opacity(_ image: NSBitmapImageRep, _ x: Range<Int>) -> Double {
        var most = 0.0
        for column in (x.lowerBound * 2)..<(x.upperBound * 2) {
            for row in 20..<(image.pixelsHigh - 20) {
                most = max(most, Double(image.colorAt(x: column, y: row)?.alphaComponent ?? 0))
            }
        }
        return most
    }

    /// The card's left edge, and what the app shows at its right end.
    static let edge = 0..<1
    static let trailing = 360..<384

    @MainActor
    static func testTheCardKeepsItsHeight() {
        for progress in [nil, 0.5] {
            for isEnabled in [true, false] {
                precondition(image(progress: progress, isEnabled: isEnabled).pixelsHigh == 144, "72 pt, as the player")
            }
        }
    }

    @MainActor
    static func testEachAppDimsItsOwnPart() {
        let normal = image()
        let card = image(isEnabled: false, dimming: .card)
        let contents = image(isEnabled: false, dimming: .contents)
        for dimmed in [card, contents] {
            let ratio = opacity(dimmed, trailing) / opacity(normal, trailing)
            precondition(abs(ratio - 0.6) < 0.03, "what is on the card is dimmed once: \(ratio)")
        }
        precondition(opacity(card, edge) < opacity(normal, edge) * 0.75, "the Mac dims the surface")
        precondition(opacity(contents, edge) == opacity(normal, edge), "the iPhone leaves it")
    }

    @MainActor
    static func testADownloadIsNeverDimmed() {
        let normal = image()
        for dimming in [NoteAudioDownloadCard<Text>.Dimming.card, .contents] {
            let running = image(progress: 0.5, isEnabled: false, dimming: dimming)
            precondition(opacity(running, trailing) == opacity(normal, trailing), "it can always be stopped")
            precondition(opacity(running, edge) == opacity(normal, edge))
        }
    }
}
