import QuillDesignTokens
import SwiftUI

// A side of the Keep/Use comparison that has speakers (#985): the turns as
// the note shows them, to read only, so choosing a side doesn't change its
// shape.

/// One turn of a compared transcript. The app fills it from its labels.
public struct NoteComparisonTurn: Identifiable, Equatable, Sendable {
    public let id: UUID
    let name: String
    /// Nil for someone unknown.
    let color: Int?
    let time: String
    /// The badge's text when people talk at the same time.
    let overlap: String?
    /// Its part of the transcript in UTF-16, with the spaces around it.
    let length: Int

    public init(id: UUID, name: String, color: Int?, time: String, overlap: String?, length: Int) {
        self.id = id
        self.name = name
        self.color = color
        self.time = time
        self.overlap = overlap
        self.length = length
    }
}

/// A transcript as turns: who says it and when, above what they say. The text
/// takes the font around it.
public struct NoteComparisonTurns: View {
    private let turns: [NoteComparisonTurn]
    private let transcript: String
    private let pieces: [NoteTextChanges.Piece]?

    /// - Parameter pieces: the whole transcript's pieces; nil marks nothing.
    public init(_ turns: [NoteComparisonTurn], transcript: String, pieces: [NoteTextChanges.Piece]?) {
        self.turns = turns
        self.transcript = transcript
        self.pieces = pieces
    }

    public var body: some View {
        // Cut again only when the text, the marks, or the speakers change.
        Rows(turns: turns, transcript: transcript, pieces: pieces).equatable()
    }
}

private struct Rows: View, Equatable {
    let turns: [NoteComparisonTurn]
    let transcript: String
    let pieces: [NoteTextChanges.Piece]?

    nonisolated static func == (a: Rows, b: Rows) -> Bool {
        a.turns == b.turns && a.pieces == b.pieces && a.transcript == b.transcript
    }

    var body: some View {
        let texts = NoteTextChanges.split(
            pieces ?? [.init(text: transcript, isChanged: false)], lengths: turns.map(\.length))
        // A long meeting has a thousand turns, so only the ones in view are drawn.
        LazyVStack(alignment: .leading, spacing: QuillSpacing.space4) {
            ForEach(Array(zip(turns, texts)), id: \.0.id) { turn, pieces in
                VStack(alignment: .leading, spacing: QuillSpacing.space2) {
                    heading(turn)
                    NoteComparisonText(pieces.map(\.text).joined(), pieces: pieces)
                }
                .padding(.vertical, QuillSpacing.space6)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func heading(_ turn: NoteComparisonTurn) -> some View {
        HStack(spacing: QuillSpacing.space8) {
            NoteSpeakerName(color: turn.color, name: turn.name).lineLimit(1)
            Text(verbatim: turn.time)
                #if os(macOS)
                .font(.system(size: 11, design: .monospaced))
                #else
                .font(.caption.monospacedDigit())
                #endif
                .foregroundStyle(.secondary)
                .fixedSize()
            if let overlap = turn.overlap { NoteSpeakerOverlapBadge(overlap).fixedSize() }
        }
        // The text's line spacing isn't the heading's. A long name is cut
        // before the time is.
        .lineSpacing(0)
        .frame(minHeight: QuillSpacing.space20)
    }
}

extension NoteTextChanges {
    /// A text's pieces cut into parts of these lengths in UTF-16, each
    /// without the spaces around it.
    public static func split(_ pieces: [Piece], lengths: [Int]) -> [[Piece]] {
        var parts: [[Piece]] = []
        var index = 0, offset = 0
        for length in lengths {
            var left = length
            var part: [Piece] = []
            while left > 0, index < pieces.count {
                let text = pieces[index].text as NSString
                let taken = min(left, text.length - offset)
                if taken > 0 {
                    part.append(Piece(
                        text: text.substring(with: NSRange(location: offset, length: taken)),
                        isChanged: pieces[index].isChanged))
                }
                left -= taken
                offset += taken
                if offset >= text.length { (index, offset) = (index + 1, 0) }
            }
            parts.append(trimmed(part))
        }
        return parts
    }

    private static func trimmed(_ part: [Piece]) -> [Piece] {
        var part = part
        while let first = part.first {
            let text = String(first.text.drop { $0.isWhitespace })
            if text.isEmpty { part.removeFirst(); continue }
            part[0] = Piece(text: text, isChanged: first.isChanged)
            break
        }
        while let last = part.last {
            var text = last.text
            while text.last?.isWhitespace == true { text.removeLast() }
            if text.isEmpty { part.removeLast(); continue }
            part[part.count - 1] = Piece(text: text, isChanged: last.isChanged)
            break
        }
        return part
    }
}
