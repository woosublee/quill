import SwiftUI
import QuillDesignTokens
import QuillNoteUI

/// The note row's shared parts (#736 step 9). Both apps measure the row's
/// height from the same hidden template; on the Mac its fixed fonts must
/// give `size-note-row`, the 80 pt the row always had (decision 4). The
/// work indicator is a ring only while the progress is known (decision 1).
@main
struct NoteListRowPartsTests {
    @MainActor
    static func main() {
        testMacTemplateMeasuresTheNoteRowToken()
        testMetaStrutHoldsTheTallestMetaItem()
        testWorkIndicatorShowsTheRingOnlyWithProgress()
        testSpinnerAngleFollowsTheClock()
        print("NoteListRowPartsTests passed")
    }

    /// The template and the strut are hidden, which renders no image, so
    /// each is measured beside a 1 pt visible dot.
    @MainActor
    private static func height<V: View>(_ view: V) -> CGFloat {
        let renderer = ImageRenderer(content: HStack(alignment: .top, spacing: 0) {
            view
            Color.black.frame(width: 1, height: 1)
        }.fixedSize())
        renderer.scale = 1
        return renderer.nsImage?.size.height ?? -1
    }

    @MainActor
    private static func width<V: View>(_ view: V) -> CGFloat {
        let renderer = ImageRenderer(content: HStack(spacing: 0) {
            view
            Color.black.frame(width: 1, height: 1)
        }.fixedSize())
        renderer.scale = 1
        return renderer.nsImage?.size.width ?? -1
    }

    /// Catches: measuring the Mac row from the template moving it off the
    /// 80 pt it had while its height was fixed.
    @MainActor
    private static func testMacTemplateMeasuresTheNoteRowToken() {
        let template = height(NoteListRowHeightTemplate(fonts: .mac).frame(width: 200))
        let row = template + 2 * NoteListRowLayout.verticalPadding
        precondition(row == QuillControlSize.noteRow, "Mac row measures \(row), expected \(QuillControlSize.noteRow)")
    }

    /// Catches (quill-universal-private#345): a badge taller than the date
    /// making only badged rows' meta line taller.
    @MainActor
    private static func testMetaStrutHoldsTheTallestMetaItem() {
        let strut = height(NoteListRowMetaStrut(fonts: .mac))
        let badge = height(NoteRowBadge(NoteListRowLayout.heightTemplateLine))
        let date = height(Text(verbatim: NoteListRowLayout.heightTemplateLine).font(NoteListRowFonts.mac.meta))
        precondition(strut >= badge && strut >= date && strut >= NoteListRowLayout.statusSlot)
        precondition(width(NoteListRowMetaStrut(fonts: .mac)) == 1, "the strut takes no width")
    }

    @MainActor
    private static func testWorkIndicatorShowsTheRingOnlyWithProgress() {
        let slot = NoteListRowLayout.statusSlot
        precondition(height(NoteRowWorkIndicator(fraction: 0.4, color: .orange)) == slot, "progress shows the ring")
        precondition(height(NoteRowWorkIndicator(fraction: nil, color: .orange)) == 8, "no progress shows the arc")
        precondition(height(NoteRowWorkIndicator(fraction: 0, color: .orange)) == 8, "zero progress shows the arc")
    }

    /// Catches: a looping animation restarted in `onAppear` leaving a still
    /// arc after a list row scrolls away and back. The angle is the clock's.
    @MainActor
    private static func testSpinnerAngleFollowsTheClock() {
        let period = QuillCurve.spinnerRow.duration
        let start = Date(timeIntervalSinceReferenceDate: 1_000 * period)
        precondition(abs(NoteRowSpinner.angle(at: start)) < 0.001)
        precondition(abs(NoteRowSpinner.angle(at: start.addingTimeInterval(period / 4)) - 90) < 0.001)
        precondition(abs(NoteRowSpinner.angle(at: start.addingTimeInterval(period)) ) < 0.001)
    }
}
