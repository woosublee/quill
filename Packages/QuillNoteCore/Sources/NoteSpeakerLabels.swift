import Foundation

/// When each speaker talks and when each word is said, as the model finds
/// them in a recording (#190).
public struct SpeakerTimeline: Codable, Equatable, Sendable {
    public struct Segment: Codable, Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var speaker: Int

        public init(start: Double, end: Double, speaker: Int) {
            self.start = start
            self.end = end
            self.speaker = speaker
        }
    }

    public struct Word: Codable, Equatable, Sendable {
        public var text: String
        public var start: Double
        public var end: Double

        public init(text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    public var duration: Double
    public var segments: [Segment]
    public var words: [Word]

    public init(duration: Double, segments: [Segment], words: [Word]) {
        self.duration = duration
        self.segments = segments
        self.words = words
    }
}

/// Who said which part of a note's transcript (#190). The transcript itself
/// stays the note's own: labels are a list of turns that together cover it
/// from start to end, in UTF-16 lengths, with the text they were made for.
/// When the note's transcript changes, `fitted(to:)` moves them to the new
/// text, keeping names and corrections.
public struct NoteSpeakerLabels: Codable, Equatable, Sendable {
    public struct Speaker: Codable, Equatable, Identifiable, Sendable {
        /// The number shown until the speaker has a name ("Speaker 2"). It
        /// doesn't change when others are merged or removed.
        public let id: Int
        public var name: String?
        /// The color chosen for them, from 1; nil goes by the number.
        public fileprivate(set) var color: Int?

        public init(id: Int, name: String? = nil) {
            self.id = id
            self.name = name
        }

        /// From 1 to `NoteSpeakerColor.count`.
        public var shownColor: Int {
            (max(1, color ?? id) - 1) % NoteSpeakerColor.count + 1
        }
    }

    public struct Turn: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        /// Nil when the speaker isn't known.
        public var speaker: Int?
        public var start: Double
        public var end: Double
        /// Its part of the transcript, with the spaces after it.
        public var length: Int
        /// Someone else talks during most of it, so it's more likely wrong.
        public var overlaps: Bool

        public init(id: UUID = UUID(), speaker: Int?, start: Double, end: Double, length: Int, overlaps: Bool = false) {
            self.id = id
            self.speaker = speaker
            self.start = start
            self.end = end
            self.length = length
            self.overlaps = overlaps
        }
    }

    public static let currentVersion = 1
    public private(set) var version = NoteSpeakerLabels.currentVersion
    public private(set) var transcript: String
    public private(set) var speakers: [Speaker]
    public private(set) var turns: [Turn]
    /// Labels are kept but the transcript shows without them.
    public var isHidden = false

    init(transcript: String, speakers: [Speaker], turns: [Turn], isHidden: Bool = false) {
        self.transcript = transcript
        self.speakers = speakers
        self.turns = turns
        self.isHidden = isHidden
        tidy()
    }

    /// False for a file that doesn't fit its own text, which would draw the
    /// wrong parts of the transcript.
    public var isValid: Bool {
        version == Self.currentVersion
            && turns.allSatisfy { $0.length > 0 }
            && turnsCoverTranscript
            && turns.allSatisfy { turn in turn.speaker.map { id in speakers.contains { $0.id == id } } ?? true }
            && Set(speakers.map(\.id)).count == speakers.count
            && Set(turns.map(\.id)).count == turns.count
    }

    /// Subtracts, since lengths in a broken file could overflow a sum.
    private var turnsCoverTranscript: Bool {
        var left = transcript.utf16.count
        for turn in turns {
            guard turn.length <= left else { return false }
            left -= turn.length
        }
        return left == 0
    }

    // MARK: Reading

    /// The labels fit this very text. Two spellings of one character are
    /// equal as strings but not in length.
    public func fits(_ text: String) -> Bool { transcript.utf16.elementsEqual(text.utf16) }

    public func speaker(_ id: Int?) -> Speaker? {
        id.flatMap { id in speakers.first { $0.id == id } }
    }

    /// Each turn with its text, without the spaces around it.
    public var turnTexts: [(turn: Turn, text: String)] {
        let text = transcript as NSString
        var location = 0
        return turns.map { turn in
            defer { location += turn.length }
            let part = text.substring(with: NSRange(location: location, length: turn.length))
            return (turn, part.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    public func talkTime(of speaker: Int) -> Double {
        turns.lazy.filter { $0.speaker == speaker }.reduce(0) { $0 + max(0, $1.end - $1.start) }
    }

    public func turnCount(of speaker: Int) -> Int {
        turns.lazy.filter { $0.speaker == speaker }.count
    }

    /// The transcript as text with each speaker's name above what they say,
    /// for copying and saving.
    public func namedText(name: (Speaker?) -> String, time: ((Double) -> String)? = nil) -> String {
        namedText(turnTexts, name: name, time: time)
    }

    /// The same for a part of the transcript that starts in one turn and ends
    /// in another, or the same one. Offsets are in UTF-16, in each turn's text
    /// as it's shown (`turnTexts`). Empty when a turn isn't there.
    public func namedText(
        from start: (turn: UUID, offset: Int), to end: (turn: UUID, offset: Int),
        name: (Speaker?) -> String, time: ((Double) -> String)? = nil
    ) -> String {
        let all = turnTexts
        guard let first = all.firstIndex(where: { $0.turn.id == start.turn }),
              let last = all.firstIndex(where: { $0.turn.id == end.turn }), first <= last else { return "" }
        let part = all[first...last].map { turn, text in
            let text = text as NSString
            let to = turn.id == end.turn ? min(max(0, end.offset), text.length) : text.length
            let from = turn.id == start.turn ? min(max(0, start.offset), to) : 0
            return (turn: turn, text: text.substring(with: NSRange(location: from, length: to - from))
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return namedText(part, name: name, time: time)
    }

    private func namedText(
        _ parts: [(turn: Turn, text: String)], name: (Speaker?) -> String, time: ((Double) -> String)?
    ) -> String {
        parts.filter { !$0.text.isEmpty }.map { turn, text in
            let heading = name(speaker(turn.speaker)) + (time.map { " (\($0(turn.start)))" } ?? "")
            return heading + "\n" + text
        }.joined(separator: "\n\n")
    }

    /// The transcript as a summary reads it: one line per turn, starting with
    /// the speaker.
    public func summaryText(name: (Speaker?) -> String) -> String {
        turnTexts.filter { !$0.text.isEmpty }.map { turn, text in
            name(speaker(turn.speaker)) + ": "
                + text.split(whereSeparator: \.isNewline).joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// A quote taken from `summaryText`, as the transcript has it: without the
    /// names, and with the transcript's own line breaks, so it's found there
    /// letter for letter. Nil when the transcript doesn't have it.
    public func transcriptQuote(_ quote: String, name: (Speaker?) -> String) -> String? {
        let lines = quoteLines(quote, name: name)
        // Where one turn ends and the next starts, Chinese and Japanese have
        // no space.
        let pattern = lines.map { line in
            line.split(whereSeparator: \.isWhitespace)
                .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
        }.joined(separator: "\\s*")
        guard !pattern.isEmpty, let range = transcript.range(of: pattern, options: .regularExpression)
        else { return nil }
        return String(transcript[range])
    }

    /// The quote's lines without the names that start them.
    private func quoteLines(_ quote: String, name: (Speaker?) -> String) -> [String] {
        let prefixes = (speakers.map { name($0) } + [name(nil)]).map { $0 + ":" }.sorted { $0.count > $1.count }
        return quote.split(whereSeparator: \.isNewline).map { line -> String in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard let prefix = prefixes.first(where: { line.hasPrefix($0) }) else { return line }
            return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }

    /// One turn as the transcript shows it.
    public struct DisplayTurn: Identifiable, Equatable, Sendable {
        public let turn: Turn
        /// Without the spaces around it.
        public let text: String
        /// The spaces before the text in the turn's part of the transcript.
        public let leading: Int
        /// The part of `text` to highlight, in UTF-16.
        public let highlight: NSRange?
        public var id: UUID { turn.id }
    }

    /// `highlighted` is a part of the transcript, such as a summary's quote.
    public func displayTurns(highlighting highlighted: NSRange? = nil) -> [DisplayTurn] {
        let whole = transcript as NSString
        var location = 0
        return turns.map { turn in
            defer { location += turn.length }
            let part = whole.substring(with: NSRange(location: location, length: turn.length))
            let leading = part.prefix { $0.isWhitespace }.utf16.count
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = NSRange(location: location + leading, length: text.utf16.count)
            let shared = highlighted.map { NSIntersectionRange($0, shown) }
            return DisplayTurn(
                turn: turn, text: text, leading: leading,
                highlight: shared.flatMap {
                    $0.length > 0 ? NSRange(location: $0.location - shown.location, length: $0.length) : nil
                })
        }
    }

    /// The turn playing at a time in the recording.
    public func turn(atTime time: Double) -> Turn? {
        turns.last { $0.start <= time + 0.05 }
    }

    /// The turn a part of the transcript starts in.
    public func turn(atUTF16Offset offset: Int) -> Turn? {
        var end = 0
        return turns.first { turn in
            end += turn.length
            return offset < end
        }
    }

    // MARK: Editing

    /// Nil or only spaces goes back to the number.
    public mutating func rename(_ id: Int, to name: String?) {
        guard let index = speakers.firstIndex(where: { $0.id == id }) else { return }
        let line = (name ?? "").split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        speakers[index].name = line.isEmpty ? nil : line
    }

    public mutating func setColor(_ id: Int, to color: Int) {
        guard let index = speakers.firstIndex(where: { $0.id == id }), speakers[index].shownColor != color
        else { return }
        speakers[index].color = nil
        if speakers[index].shownColor != color { speakers[index].color = color }
    }

    /// Replaces what one turn says, as typed in it. The spaces around the
    /// text stay. Text with nothing left removes the turn.
    public mutating func replaceText(of id: UUID, with newText: String) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        let location = turns[..<index].reduce(0) { $0 + $1.length }
        let range = NSRange(location: location, length: turns[index].length)
        let whole = transcript as NSString
        let old = whole.substring(with: range)
        let typed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != old.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        let replacement: String
        if typed.isEmpty {
            replacement = ""
        } else {
            let leading = String(old.prefix { $0.isWhitespace })
            let trailing = String(old.reversed().prefix { $0.isWhitespace }.reversed())
            replacement = leading + typed + trailing
        }
        transcript = whole.replacingCharacters(in: range, with: replacement)
        turns[index].length = replacement.utf16.count
        tidy()
    }

    /// A speaker the model didn't find. It goes away again if no turn is
    /// given to it before the next edit.
    private mutating func addSpeaker() -> Int {
        let id = (speakers.map(\.id).max() ?? 0) + 1
        speakers.append(Speaker(id: id))
        return id
    }

    public enum Target: Equatable, Sendable {
        case speaker(Int)
        case newSpeaker
    }

    /// Gives turns to another speaker. Returns the speaker they went to.
    @discardableResult
    public mutating func move(_ ids: Set<UUID>, to target: Target) -> Int? {
        guard turns.contains(where: { ids.contains($0.id) }), let speaker = resolve(target) else { return nil }
        for index in turns.indices where ids.contains(turns[index].id) {
            turns[index].speaker = speaker
            turns[index].overlaps = false
        }
        tidy()
        return speaker
    }

    /// Where "Different Speaker from Here" cuts text with the cursor at
    /// `cursor` (UTF-16): before the word the cursor is in, never through it.
    /// Nil when one side would have no text.
    public static func splitOffset(in text: String, cursor: Int) -> Int? {
        let whole = text as NSString
        guard cursor >= 0, cursor <= whole.length else { return nil }
        var offset = cursor
        // Words hold no line breaks, so the cursor's line is enough.
        let line = whole.lineRange(for: NSRange(location: cursor, length: 0))
        whole.enumerateSubstrings(in: line, options: [.byWords, .substringNotRequired]) { _, word, _, stop in
            if word.location < cursor, cursor < NSMaxRange(word) { offset = word.location }
            if word.location >= cursor { stop.pointee = true }
        }
        guard hasText(whole.substring(to: offset)), hasText(whole.substring(from: offset)) else { return nil }
        return offset
    }

    /// Cuts a turn at a UTF-16 offset of its text and gives the rest to
    /// another speaker. False when a side would have no text.
    @discardableResult
    public mutating func split(_ id: UUID, at offset: Int, to target: Target) -> Bool {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return false }
        let turn = turns[index]
        guard offset > 0, offset < turn.length else { return false }
        let location = turns[..<index].reduce(0) { $0 + $1.length }
        let text = transcript as NSString
        // Never inside one character, such as an emoji.
        let character = text.rangeOfComposedCharacterSequence(at: location + offset)
        let cut = character.location - location
        let first = text.substring(with: NSRange(location: location, length: cut))
        let second = text.substring(with: NSRange(location: location + cut, length: turn.length - cut))
        guard Self.hasText(first), Self.hasText(second), let speaker = resolve(target) else { return false }

        let share = Double(Self.compared(first).count) / Double(max(1, Self.compared(first + second).count))
        let time = turn.start + (turn.end - turn.start) * share
        turns[index].length = cut
        turns[index].end = time
        turns.insert(
            Turn(speaker: speaker, start: time, end: turn.end, length: turn.length - cut), at: index + 1)
        tidy()
        return true
    }

    /// Gives everything one speaker said to another.
    public mutating func merge(_ id: Int, into other: Int) {
        guard id != other, speaker(id) != nil, speaker(other) != nil else { return }
        for index in turns.indices where turns[index].speaker == id { turns[index].speaker = other }
        tidy()
    }

    private mutating func resolve(_ target: Target) -> Int? {
        switch target {
        case .speaker(let id): return speaker(id)?.id
        case .newSpeaker: return addSpeaker()
        }
    }

    /// Neighbouring turns of one speaker read as one, and a speaker nobody's
    /// words belong to is gone.
    private mutating func tidy() {
        var result: [Turn] = []
        for turn in turns where turn.length > 0 {
            if let last = result.last, last.speaker == turn.speaker {
                result[result.count - 1].length += turn.length
                result[result.count - 1].end = max(last.end, turn.end)
                result[result.count - 1].overlaps = last.overlaps && turn.overlaps
            } else {
                result.append(turn)
            }
        }
        turns = result
        let used = Set(turns.compactMap(\.speaker))
        speakers.removeAll { !used.contains($0.id) }
    }

    // MARK: Making

    public enum Outcome: Equatable, Sendable {
        case labels(NoteSpeakerLabels)
        /// One voice (or none), so labels would add nothing.
        case singleSpeaker
        /// What the model heard isn't what the transcript says, such as in a
        /// language it doesn't know: any labels would be guesses.
        case noMatch
    }

    /// The least part of the transcript that has to match. Two good
    /// transcriptions of a recording share far more.
    private static let leastMatch = 0.3

    /// Puts the model's speakers on the note's transcript.
    public static func make(transcript: String, timeline: SpeakerTimeline) -> Outcome {
        let known = speakersWorthShowing(timeline)
        let words = timeline.words.filter { !compared($0.text).isEmpty }
        guard known.count > 1, !words.isEmpty, hasText(transcript) else { return .singleSpeaker }

        // Who says each timed word, then the same for each of its characters.
        let segments = timeline.segments.sorted { $0.start < $1.start }
        // For each segment, the one ending latest up to it: a short "yes"
        // inside someone's long turn starts later but ends sooner.
        var latest: [Int] = []
        for index in segments.indices {
            let before = latest.last ?? index
            latest.append(segments[index].end > segments[before].end ? index : before)
        }
        let reach = latest.map { segments[$0].end }
        var source: [Character] = []
        var marks: [Mark] = []
        for word in words {
            let mark = mark(for: word, segments: segments, latest: latest, reach: reach, known: known)
            for character in compared(word.text) {
                source.append(character)
                marks.append(mark)
            }
        }
        let least = Int((leastMatch * Double(compared(transcript).count)).rounded(.up))
        guard let turns = turns(for: transcript, source: source, marks: marks, leastMatched: least)
        else { return .noMatch }

        // Numbers follow the order people first speak.
        var order: [Int: Int] = [:]
        for speaker in turns.compactMap(\.speaker) where order[speaker] == nil { order[speaker] = order.count + 1 }
        guard order.count > 1 else { return .singleSpeaker }
        let numbered = turns.map { turn -> Turn in
            var turn = turn
            turn.speaker = turn.speaker.flatMap { order[$0] }
            return turn
        }
        return .labels(NoteSpeakerLabels(
            transcript: transcript, speakers: order.values.sorted().map { Speaker(id: $0) }, turns: numbered))
    }

    /// The same labels on a changed transcript: an edit, or a new
    /// transcription of the same recording. Nil when no text is left, or too
    /// little of it is the same to say who says the rest.
    public func fitted(to newTranscript: String) -> NoteSpeakerLabels? {
        if fits(newTranscript) { return self }
        guard Self.hasText(newTranscript) else { return nil }
        var source: [Character] = []
        var marks: [Mark] = []
        for (turn, text) in turnTexts {
            let characters = Self.compared(text)
            for (index, character) in characters.enumerated() {
                func time(_ index: Int) -> Double {
                    turn.start + (turn.end - turn.start) * Double(index) / Double(characters.count)
                }
                source.append(character)
                marks.append(Mark(
                    speaker: turn.speaker, start: time(index), end: time(index + 1), overlaps: turn.overlaps,
                    turn: turn.id))
            }
        }
        // Of the shorter text, so adding or removing a lot is still an edit.
        let least = max(1, min(source.count, Self.compared(newTranscript).count) / 10)
        guard let turns = Self.turns(for: newTranscript, source: source, marks: marks, leastMatched: least)
        else { return nil }
        return NoteSpeakerLabels(transcript: newTranscript, speakers: speakers, turns: turns, isHidden: isHidden)
    }

    private struct Mark {
        var speaker: Int?
        var start: Double
        var end: Double
        var overlaps: Bool
        /// The turn it was in, so an edit keeps the turns' identity.
        var turn: UUID?
    }

    /// A voice heard for only a few seconds is more often a mistake than a
    /// person; its words show as unknown instead of as one more speaker. Two
    /// such speakers turned up in the four real meetings tried (#190).
    private static func speakersWorthShowing(_ timeline: SpeakerTimeline) -> Set<Int> {
        var time: [Int: Double] = [:]
        for segment in timeline.segments { time[segment.speaker, default: 0] += segment.end - segment.start }
        let total = time.values.reduce(0, +)
        let least = min(10, max(1, total * 0.01))
        return Set(time.filter { $0.value >= least }.keys)
    }

    private static func mark(
        for word: SpeakerTimeline.Word, segments: [SpeakerTimeline.Segment], latest: [Int], reach: [Double],
        known: Set<Int>
    ) -> Mark {
        var overlap: [Int: Double] = [:]
        // The first segment that can still reach this word.
        var low = 0, high = reach.count
        while low < high {
            let middle = (low + high) / 2
            if reach[middle] <= word.start { low = middle + 1 } else { high = middle }
        }
        var index = low
        while index < segments.count, segments[index].start < word.end {
            let shared = min(segments[index].end, word.end) - max(segments[index].start, word.start)
            if shared > 0 { overlap[segments[index].speaker, default: 0] += shared }
            index += 1
        }
        let length = max(word.end - word.start, 0.01)
        // A lower number wins a tie, so the same input gives the same labels.
        let ranked = overlap.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        if let best = ranked.first {
            return Mark(
                speaker: known.contains(best.key) ? best.key : nil, start: word.start, end: word.end,
                overlaps: ranked.count > 1 && ranked[1].value >= length / 2)
        }
        // Between segments: the nearest one, if it's close.
        let candidates = (low > 0 ? [segments[latest[low - 1]]] : []) + (low < segments.count ? [segments[low]] : [])
        let near = candidates.min {
            distance($0, word) < distance($1, word)
        }
        guard let near, distance(near, word) <= 1, known.contains(near.speaker) else {
            return Mark(speaker: nil, start: word.start, end: word.end, overlaps: false)
        }
        return Mark(speaker: near.speaker, start: word.start, end: word.end, overlaps: false)
    }

    private static func distance(_ segment: SpeakerTimeline.Segment, _ word: SpeakerTimeline.Word) -> Double {
        max(segment.start - word.end, word.start - segment.end, 0)
    }

    /// Turns that cover `transcript`, each word of it taking the speaker most
    /// of its characters match.
    private static func turns(
        for transcript: String, source: [Character], marks: [Mark], leastMatched: Int
    ) -> [Turn]? {
        // Each word with the spaces after it; spaces before the first word
        // belong to it.
        let text = transcript as NSString
        var pieces: [(length: Int, characters: [Character])] = []
        var location = 0
        while location < text.length {
            var end = location
            func isSpace(_ index: Int) -> Bool {
                Unicode.Scalar(text.character(at: index)).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
            }
            while end < text.length, isSpace(end) { end += 1 }
            while end < text.length, !isSpace(end) { end += 1 }
            while end < text.length, isSpace(end) { end += 1 }
            let piece = text.substring(with: NSRange(location: location, length: end - location))
            for part in Self.wordsWithoutSpaces(piece) { pieces.append((part.utf16.count, compared(part))) }
            location = end
        }
        let characters = pieces.flatMap(\.characters)
        guard let (matches, matched) = SpeakerTextAlignment.align(characters, to: source),
              matched >= leastMatched else { return nil }

        struct Piece { var length: Int; var speaker: Int?; var start: Double; var end: Double; var overlaps: Bool; var turn: UUID? }
        var labelled: [Piece] = []
        var offset = 0
        for piece in pieces {
            let found = matches[offset..<(offset + piece.characters.count)].map { marks[$0] }
            offset += piece.characters.count
            guard let first = found.first, let last = found.last else {
                // Only punctuation: it goes with the word before it.
                if labelled.isEmpty {
                    labelled.append(Piece(length: piece.length, speaker: marks.first?.speaker ?? nil,
                        start: marks.first?.start ?? 0, end: marks.first?.start ?? 0, overlaps: false, turn: nil))
                } else {
                    labelled[labelled.count - 1].length += piece.length
                }
                continue
            }
            var votes: [Int: Int] = [:]
            for mark in found { votes[mark.speaker ?? -1, default: 0] += 1 }
            let winner = votes.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key
            let speaker = winner == -1 ? nil : winner
            labelled.append(Piece(
                length: piece.length, speaker: speaker, start: first.start, end: max(first.start, last.end),
                overlaps: found.filter(\.overlaps).count * 2 > found.count,
                turn: found.first { $0.speaker == speaker }?.turn))
        }

        var result: [(turn: Turn, pieces: Int, overlapping: Int)] = []
        var usedIDs = Set<UUID>()
        for piece in labelled {
            if let last = result.last, last.turn.speaker == piece.speaker {
                result[result.count - 1].turn.length += piece.length
                result[result.count - 1].turn.end = max(last.turn.end, piece.end)
                result[result.count - 1].pieces += 1
                result[result.count - 1].overlapping += piece.overlaps ? 1 : 0
            } else {
                let id = piece.turn.flatMap { usedIDs.insert($0).inserted ? $0 : nil } ?? UUID()
                result.append((
                    Turn(id: id, speaker: piece.speaker, start: piece.start, end: piece.end, length: piece.length),
                    1, piece.overlaps ? 1 : 0))
            }
        }
        return result.map { entry in
            var turn = entry.turn
            turn.overlaps = entry.overlapping * 2 > entry.pieces
            return turn
        }
    }

    /// Cuts text of a script written without spaces (Chinese, Japanese,
    /// Thai, and their neighbours) into words, so two people in one line can
    /// be told apart. Other text stays whole. Together the parts are `text`.
    private static func wordsWithoutSpaces(_ text: String) -> [String] {
        let usesNoSpaces = text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, // Thai, Lao, Burmese, Khmer
                 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x2FFFF: // kana, Han
                return true
            default:
                return false
            }
        }
        guard usesNoSpaces else { return [text] }
        var starts: [String.Index] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            starts.append(range.lowerBound)
        }
        guard starts.count > 1 else { return [text] }
        // What comes before the first word goes with it, and punctuation with
        // the word before it.
        return starts.indices.map { index in
            let start = index == 0 ? text.startIndex : starts[index]
            let end = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            return String(text[start..<end])
        }
    }

    /// The characters that count when two transcripts are compared.
    static func compared(_ text: String) -> [Character] {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func hasText(_ text: String) -> Bool { !compared(text).isEmpty }
}
