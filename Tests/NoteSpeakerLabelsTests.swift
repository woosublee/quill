import Foundation
import QuillNoteCore

/// Speaker labels on a note's transcript (#190): how the model's speakers and
/// timed words land on the text, how corrections change them, and how they
/// follow a changed transcript. Synthetic text only.
@main
struct NoteSpeakerLabelsTests {
    static func main() {
        testLabelsLandOnAnotherTranscript()
        testTurnsCoverTheWholeTranscript()
        testTextWithoutSpaces()
        testWordJustAfterALongTurn()
        testBriefVoiceIsUnknown()
        testOneVoiceGetsNoLabels()
        testOverlapIsMarked()
        testEditing()
        testSplitting()
        testFittingAnEdit()
        testFittingANewTranscription()
        testTypingInATurn()
        testNamedText()
        testStoredForm()
        testNameSuggestions()
        testUnrelatedText()
        testColors()
        testRecord()
        testDisplayTurns()
        testActions()
        testLongTranscripts()
        print("NoteSpeakerLabelsTests passed")
    }

    /// One second per word, one segment per run of words.
    static func timeline(_ runs: [(Int, String)], gap: Double = 0) -> SpeakerTimeline {
        var segments: [SpeakerTimeline.Segment] = []
        var words: [SpeakerTimeline.Word] = []
        var time = 0.0
        for (speaker, text) in runs {
            let start = time
            for word in text.split(separator: " ") {
                words.append(.init(text: String(word), start: time, end: time + 0.9))
                time += 1
            }
            segments.append(.init(start: start, end: time - 0.1, speaker: speaker))
            time += gap
        }
        return SpeakerTimeline(duration: time, segments: segments, words: words)
    }

    static func labels(_ transcript: String, _ timeline: SpeakerTimeline) -> NoteSpeakerLabels {
        guard case .labels(let labels) = NoteSpeakerLabels.make(transcript: transcript, timeline: timeline) else {
            preconditionFailure("expected labels")
        }
        precondition(labels.isValid, "labels must cover their transcript")
        return labels
    }

    static func summary(_ labels: NoteSpeakerLabels) -> [String] {
        labels.turnTexts.map { "\($0.turn.speaker.map(String.init) ?? "?"): \($0.text)" }
    }

    static let meeting: [(Int, String)] = [
        (5, "그럼 회의를 시작할게요 오늘은 일정부터 볼게요"),
        (2, "네 저는 금요일까지 끝낼 수 있어요"),
        (5, "좋아요 다음 안건으로 넘어갈게요"),
    ]

    static func testLabelsLandOnAnotherTranscript() {
        // Other spacing, punctuation, and one misheard word.
        let transcript = "그럼 회의를 시작할게요. 오늘은 일정부터 볼게요. 네, 저는 금요일까지 끝낼수 있어요. 좋아요, 다음 안전으로 넘어갈게요."
        let labels = labels(transcript, timeline(meeting))
        precondition(summary(labels) == [
            "1: 그럼 회의를 시작할게요. 오늘은 일정부터 볼게요.",
            "2: 네, 저는 금요일까지 끝낼수 있어요.",
            "1: 좋아요, 다음 안전으로 넘어갈게요.",
        ], "numbers follow the order people first speak: \(summary(labels))")
        precondition(labels.transcript == transcript, "the transcript isn't changed")
        precondition(abs(labels.turns[1].start - 6) < 1.01, "a turn starts when its first word does")
        precondition(labels.talkTime(of: 1) > labels.talkTime(of: 2))
    }

    static func testTurnsCoverTheWholeTranscript() {
        let transcript = "\n\n— 그럼 회의를 시작할게요. 오늘은 일정부터 볼게요 …\n\n  네 저는 금요일까지 끝낼 수 있어요 👍🏽\n좋아요 다음 안건으로 넘어갈게요\n"
        let labels = labels(transcript, timeline(meeting))
        precondition(labels.turns.reduce(0) { $0 + $1.length } == transcript.utf16.count)
        precondition(labels.turnTexts[0].text.hasPrefix("— 그럼"))
        precondition(labels.turnTexts[1].text.hasSuffix("👍🏽"), "a lone symbol stays with the words before it")
    }

    /// Japanese has no spaces: two people in one line are still told apart.
    static func testTextWithoutSpaces() {
        let timeline = timeline([
            (0, "では 会議 を 始めます"), (1, "はい お願い します"), (0, "次 の 議題 です"),
        ])
        let transcript = "では会議を始めます。はい、お願いします。次の議題です。"
        let labels = labels(transcript, timeline)
        precondition(summary(labels) == ["1: では会議を始めます。", "2: はい、お願いします。", "1: 次の議題です。"], "\(summary(labels))")
    }

    /// Someone says "yes" inside a long turn, whose last word is timed just
    /// past its end: the word is still the long turn's.
    static func testWordJustAfterALongTurn() {
        let timeline = SpeakerTimeline(
            duration: 30,
            segments: [.init(start: 0, end: 10, speaker: 0), .init(start: 3, end: 5, speaker: 1),
                       .init(start: 15, end: 25, speaker: 1)],
            words: [.init(text: "길게", start: 1, end: 2), .init(text: "말하고", start: 7, end: 9),
                    .init(text: "있어요", start: 10.1, end: 10.3), .init(text: "그렇군요", start: 16, end: 18)])
        let labels = labels("길게 말하고 있어요 그렇군요", timeline)
        precondition(summary(labels) == ["1: 길게 말하고 있어요", "2: 그렇군요"], "\(summary(labels))")
    }

    static func testBriefVoiceIsUnknown() {
        let long = Array(repeating: "하나 둘 셋 넷 다섯", count: 30).joined(separator: " ")
        let other = Array(repeating: "가 나 다 라 마", count: 30).joined(separator: " ")
        let labels = labels("\(long) 글쎄요 \(other)", timeline([(0, long), (3, "글쎄요"), (1, other)]))
        precondition(labels.speakers.map(\.id) == [1, 2], "a second of one voice isn't another person")
        precondition(labels.turns.contains { $0.speaker == nil }, "its words are unknown, not someone else's")
    }

    static func testOneVoiceGetsNoLabels() {
        precondition(NoteSpeakerLabels.make(transcript: "혼자 말해요", timeline: timeline([(0, "혼자 말해요")])) == .singleSpeaker)
        precondition(NoteSpeakerLabels.make(transcript: "", timeline: timeline(meeting)) == .singleSpeaker)
        precondition(NoteSpeakerLabels.make(transcript: "글", timeline: .init(duration: 0, segments: [], words: [])) == .singleSpeaker)
    }

    static func testOverlapIsMarked() {
        var timeline = timeline(meeting)
        let second = timeline.segments[1]
        timeline.segments.append(.init(start: second.start, end: second.end - 0.05, speaker: 5))
        let labels = labels(meeting.map(\.1).joined(separator: " "), timeline)
        precondition(labels.turns.contains(where: \.overlaps), "talking over each other is marked")
    }

    static func testEditing() {
        var labels = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        labels.rename(1, to: "  민지\n팀장 ")
        precondition(labels.speaker(1)?.name == "민지 팀장", "a name is one line")
        labels.rename(1, to: "  ")
        precondition(labels.speaker(1)?.name == nil, "an empty name goes back to the number")

        let before = labels
        let last = labels.turns[2].id
        precondition(labels.move([last], to: .newSpeaker) == 3)
        precondition(labels.speakers.map(\.id) == [1, 2, 3] && labels.isValid)
        precondition(labels.move([UUID()], to: .newSpeaker) == nil && labels.speakers.count == 3,
                     "moving nothing adds nobody")
        precondition(labels.move([last], to: .speaker(9)) == nil, "an unknown speaker takes no turns")

        labels.merge(3, into: 2)
        precondition(labels.speakers.map(\.id) == [1, 2], "a merged speaker is gone")
        precondition(labels.turns.count == 2 && labels.isValid, "neighbouring turns of one speaker join")
        labels.merge(2, into: 2)
        precondition(labels.turns.count == 2, "merging with oneself changes nothing")
        precondition(before.turns.count == 3, "an earlier copy can be put back")
    }

    static func testSplitting() {
        var labels = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        let first = labels.turns[0]
        let offset = ("그럼 회의를 시작할게요 " as NSString).length
        precondition(labels.split(first.id, at: offset, to: .speaker(2)))
        precondition(Array(summary(labels).prefix(2)) == ["1: 그럼 회의를 시작할게요", "2: 오늘은 일정부터 볼게요 네 저는 금요일까지 끝낼 수 있어요"],
                     "the rest joins the next turn of the same speaker: \(summary(labels))")
        precondition(labels.isValid && labels.turns[0].end > first.start && labels.turns[0].end < first.end)
        let unchanged = labels
        precondition(!labels.split(labels.turns[0].id, at: 0, to: .newSpeaker))
        precondition(!labels.split(labels.turns[0].id, at: labels.turns[0].length, to: .newSpeaker))
        precondition(!labels.split(UUID(), at: 2, to: .newSpeaker))
        precondition(labels == unchanged, "a split that can't happen changes nothing")

        func cut(_ text: String, _ cursor: Int) -> Int? { NoteSpeakerLabels.splitOffset(in: text, cursor: cursor) }
        precondition(cut("hello there world", 8) == 6, "never through a word")
        precondition(cut("hello there world", 6) == 6 && cut("hello there world", 5) == 5)
        precondition(cut("네 저는 할게요", 3) == 2 && cut("첫 줄\n둘째 줄", 5) == 4)
        precondition(cut("hello there", 0) == nil && cut("hello there", 2) == nil && cut("hello there", 11) == nil)
        precondition(cut("hello ...", 6) == nil, "punctuation alone isn't someone speaking")
        precondition(cut("hello", 9) == nil && cut("", 0) == nil)
    }

    static func testFittingAnEdit() {
        var original = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        original.rename(2, to: "준호")
        precondition(original.fitted(to: original.transcript) == original)
        let edited = original.transcript.replacingOccurrences(of: "금요일까지", with: "다음 주 월요일까지")
        guard let fitted = original.fitted(to: edited) else { preconditionFailure("an edit keeps the labels") }
        precondition(fitted.isValid && summary(fitted)[1] == "2: 네 저는 다음 주 월요일까지 끝낼 수 있어요", "\(summary(fitted))")
        precondition(fitted.speaker(2)?.name == "준호")
        precondition(fitted.turns.map(\.id) == original.turns.map(\.id), "an edit keeps the turns")

        // Cleanup takes out the space before a Korean unit (#1055).
        let spaced = original.fitted(to: original.transcript.replacingOccurrences(of: "금요일까지", with: "11 월 26 일까지"))!
        let joined = spaced.fitted(to: spaced.transcript.replacingOccurrences(of: "11 월 26 일", with: "11월 26일"))!
        precondition(joined.isValid && summary(joined)[1] == "2: 네 저는 11월 26일까지 끝낼 수 있어요", "\(summary(joined))")
        precondition(joined.turns.map(\.id) == spaced.turns.map(\.id) && joined.turns.map(\.end) == spaced.turns.map(\.end),
                     "the turns and their times stay")

        let removed = original.transcript.replacingOccurrences(of: "네 저는 금요일까지 끝낼 수 있어요 ", with: "")
        precondition(original.fitted(to: removed)?.speakers.map(\.id) == [1], "a speaker with no words left is gone")
        precondition(original.fitted(to: " \n") == nil)
        precondition(original.fitted(to: "completely different words in another language") == nil, "no guesses")
        let dotted = original.fitted(to: original.transcript + "!")!
        precondition(dotted.talkTime(of: 1) == original.talkTime(of: 1) && dotted.turns.last!.end == original.turns.last!.end,
                     "punctuation doesn't change how long someone talks")
        // One character spelled two ways: equal strings, other lengths.
        let one = labels("Cafe\u{0301} opens now today we close it tomorrow", timeline([
            (0, "Café opens now"), (1, "today we close it tomorrow"),
        ]))
        let other = "Caf\u{00E9} opens now today we close it tomorrow"
        precondition(!one.fits(other) && one.fitted(to: other)!.isValid && one.fitted(to: other)!.fits(other))
    }

    static func testFittingANewTranscription() {
        var original = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        original.rename(1, to: "민지")
        original.isHidden = true
        let again = "그럼 회의 시작할게요. 오늘 일정부터 볼께요.\n\n네, 전 금요일까지 끝낼 수 있습니다.\n\n좋아요. 다음 안건으로 넘어갈게요."
        guard let fitted = original.fitted(to: again) else { preconditionFailure("labels follow the new text") }
        precondition(fitted.isValid && fitted.isHidden && fitted.speaker(1)?.name == "민지")
        precondition(fitted.turns.map(\.speaker) == [1, 2, 1], "\(summary(fitted))")
        precondition(summary(fitted)[1].contains("금요일까지"))
    }

    static func testTypingInATurn() {
        var labels = labels("그럼 회의를 시작할게요 오늘은 일정부터 볼게요\n\n네 저는 금요일까지 끝낼 수 있어요\n\n좋아요 다음 안건으로 넘어갈게요", timeline(meeting))
        let ids = labels.turns.map(\.id)
        labels.replaceText(of: ids[1], with: " 네, 저는 목요일까지 할게요 👍🏽 \n")
        precondition(labels.isValid && labels.turns.map(\.id) == ids)
        precondition(labels.transcript == "그럼 회의를 시작할게요 오늘은 일정부터 볼게요\n\n네, 저는 목요일까지 할게요 👍🏽\n\n좋아요 다음 안건으로 넘어갈게요",
                     "the spaces between turns stay: \(labels.transcript.debugDescription)")
        let before = labels
        labels.replaceText(of: ids[1], with: "네, 저는 목요일까지 할게요 👍🏽")
        precondition(labels == before, "the same text changes nothing")
        labels.replaceText(of: ids[1], with: "  ")
        precondition(labels.isValid && labels.speakers.map(\.id) == [1] && labels.turns.count == 1,
                     "an emptied turn goes, and its neighbours join")
    }

    static func testNamedText() {
        var labels = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        labels.rename(1, to: "민지")
        let name: (NoteSpeakerLabels.Speaker?) -> String = { $0.map { $0.name ?? "화자 \($0.id)" } ?? "화자 모름" }
        let text = labels.namedText(name: name) { "\(Int($0))초" }
        precondition(text.hasPrefix("민지 (0초)\n그럼 회의를 시작할게요 오늘은 일정부터 볼게요\n\n화자 2 ("), text)
        // A selection over several turns (#967).
        let ids = labels.turns.map(\.id)
        let end = labels.turnTexts.last!.text.utf16.count
        precondition(labels.namedText(from: (ids[0], 0), to: (ids[2], end), name: name) == labels.namedText(name: name))
        precondition(labels.namedText(from: (ids[0], 7), to: (ids[1], 4), name: name) == "민지\n시작할게요 오늘은 일정부터 볼게요\n\n화자 2\n네 저는")
        precondition(labels.namedText(from: (ids[0], 999), to: (ids[1], 0), name: name).isEmpty, "nothing between two turns")
        precondition(labels.namedText(from: (ids[1], 0), to: (UUID(), 1), name: name).isEmpty)
        let summary = labels.summaryText(name: name)
        precondition(summary.split(separator: "\n").count == 3 && summary.hasPrefix("민지: 그럼"))
        precondition(labels.transcriptQuote("화자 2: 네 저는  금요일까지", name: name) == "네 저는 금요일까지")
        precondition(labels.transcriptQuote("다음: 안건", name: name) == nil, "only speakers' names are taken off")
        precondition(labels.transcriptQuote("민지:", name: name) == nil, "a name alone was never said")
        let lines = labels.transcript.replacingOccurrences(of: "있어요 좋아요", with: "있어요\n\n좋아요")
        precondition(labels.fitted(to: lines)?.transcriptQuote("화자 2: 끝낼 수 있어요\n민지: 좋아요 다음", name: name)
            == "끝낼 수 있어요\n\n좋아요 다음", "a quote over two turns keeps the transcript's line breaks")
        // Chinese and Japanese have no space where the turns meet.
        let chinese = [(0, "今天开会讨论计划。"), (1, "好的明白没有问题。")]
        guard case .labels(let joined) = NoteSpeakerLabels.make(
            transcript: chinese.map(\.1).joined(),
            timeline: timeline(chinese.map { ($0.0, $0.1.map(String.init).joined(separator: " ")) })) else { preconditionFailure("two speakers") }
        precondition(joined.transcriptQuote("화자 1: 今天开会讨论计划。\n화자 2: 好的明白", name: name)
            == "今天开会讨论计划。好的明白", "the quote is found in the transcript")
        precondition(labels.turn(atUTF16Offset: 0)?.speaker == 1)
        precondition(labels.turn(atUTF16Offset: labels.turns[0].length)?.speaker == 2)
        precondition(labels.turn(atUTF16Offset: labels.transcript.utf16.count) == nil)
    }

    static func testStoredForm() {
        let original = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        let data = try! JSONEncoder().encode(original)
        precondition(try! JSONDecoder().decode(NoteSpeakerLabels.self, from: data) == original)
        var object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["transcript"] = "다른 글"
        let broken = try! JSONDecoder().decode(
            NoteSpeakerLabels.self, from: JSONSerialization.data(withJSONObject: object))
        precondition(!broken.isValid, "labels that don't fit their text are refused")
        var turns = object["turns"] as! [[String: Any]]
        turns[0]["length"] = Int.max
        object["turns"] = turns
        let huge = try! JSONDecoder().decode(
            NoteSpeakerLabels.self, from: JSONSerialization.data(withJSONObject: object))
        precondition(!huge.isValid, "a broken length doesn't overflow")
        // Very short, but word for word the same.
        guard case .labels(let short) = NoteSpeakerLabels.make(
            transcript: "I do", timeline: timeline([(0, "I"), (1, "do")], gap: 0.2).longer())
        else { preconditionFailure("an exact match is enough") }
        precondition(short.fitted(to: "I do too")?.speakers.count == 2, "also once something is added")
        precondition(short.fitted(to: "Something else") == nil)
    }

    /// Another language in the same script shares letters, not words.
    static func testUnrelatedText() {
        let heard = [(0, "der neue plan ist fertig und wir beginnen am montag mit der arbeit an dem bericht"),
                     (1, "das klingt gut ich schreibe heute noch die liste und schicke sie dann an alle")]
        let unrelated = "vi har talat om resan till sjön och barnen ville gärna bada hela dagen fast vattnet var kallt "
            + "sedan åt vi middag hos mormor som hade lagat fisk med potatis och färska bär från trädgården"
        guard case .noMatch = NoteSpeakerLabels.make(transcript: unrelated, timeline: timeline(heard)) else {
            preconditionFailure("labels would be guesses")
        }
        // One word in four heard differently is still the same recording.
        let words = heard.flatMap { $0.1.split(separator: " ") }.enumerated().map { $0 % 4 == 3 ? "something" : String($1) }
        guard case .labels = NoteSpeakerLabels.make(
            transcript: words.joined(separator: " "), timeline: timeline(heard)) else { preconditionFailure("the same talk") }
    }

    static func testColors() {
        var labels = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        let original = labels
        precondition(labels.speakers.map(\.shownColor) == [1, 2], "by number until one is chosen")
        precondition(NoteSpeakerLabels.Speaker(id: 13).shownColor == 1, "more speakers than colors start over")
        labels.setColor(1, to: 9)
        precondition(labels.speaker(1)?.shownColor == 9 && labels.summarySpeakers == original.summarySpeakers,
                     "a summary doesn't depend on colors")
        let data = try! JSONEncoder().encode(labels)
        precondition(try! JSONDecoder().decode(NoteSpeakerLabels.self, from: data) == labels)
        precondition(labels.fitted(to: labels.transcript + " 끝")?.speaker(1)?.shownColor == 9, "kept through an edit")
        labels.setColor(1, to: 1)
        precondition(labels == original, "their own color again")
    }

    static func testRecord() {
        let original = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        var labels = original
        let made = Date(timeIntervalSince1970: 1_000), later = Date(timeIntervalSince1970: 2_000)
        var record = NoteSpeakerRecord(labels: labels, at: made)
        precondition(!record.summarySpeakersChanged(now: labels), "no summary used them")
        record.setSummarySpeakers(labels.summarySpeakers, at: made)
        let before = record
        record.setLabels(labels, at: later)
        precondition(record == before && !record.summarySpeakersChanged(now: labels), "nothing changed")
        labels.rename(1, to: "Mina")
        record.setLabels(labels, at: later)
        precondition(record.labels == labels && record.summarySpeakersChanged(now: labels))
        precondition(labels.summarySpeakers[0].hasPrefix("Mina\n") && labels.summarySpeakers[1].hasPrefix("\n2\n"),
                     "numbers don't depend on the app's language")

        // Part of a turn given to the next speaker: the same order of speakers.
        var moved = labels
        moved.split(moved.turns[0].id, at: moved.turns[0].length / 2, to: .speaker(2))
        precondition(moved.turns.map(\.speaker) == labels.turns.map(\.speaker))
        precondition(moved.summarySpeakers != labels.summarySpeakers, "the summary may name the wrong one")

        precondition(NoteSpeakerRecord(data: record.data) == record)
        precondition(NoteSpeakerRecord(data: record.data)!.data == record.data, "the same bytes again")
        precondition(NoteSpeakerRecord(data: Data("[]".utf8)) == nil && NoteSpeakerRecord().isEmpty)

        // The later change of each part wins, whichever side it's on.
        var summarized = before
        summarized.setSummarySpeakers(["Mina"], at: Date(timeIntervalSince1970: 3_000))
        for merged in [record.merged(with: summarized), summarized.merged(with: record)] {
            precondition(merged.labels == labels && merged.summarySpeakers == ["Mina"])
        }
        precondition(record.merged(with: before) == record && before.merged(with: record) == record,
                     "an old copy sent back changes nothing")
        // Two changes at one moment settle the same way on both devices.
        var one = before, two = before
        labels.rename(1, to: "Joon")
        one.setLabels(labels, at: later)
        labels.rename(1, to: "Sora")
        two.setLabels(labels, at: later)
        precondition(one.merged(with: two) == two.merged(with: one))
        // A change follows what it replaces, also from a clock that's behind.
        var behind = record
        behind.setLabels(original, at: made)
        precondition(behind.merged(with: record).labels == original)

        // A later summary with the same speakers is still the later one.
        var again = record
        again.setSummarySpeakers(record.summarySpeakers, at: Date(timeIntervalSince1970: 9_000))
        precondition(again.merged(with: summarized).summarySpeakers == record.summarySpeakers)

        // Text deleted from the note isn't kept here, and comes back whole.
        let whole = record.labels!
        var shorter = record
        let cut = whole.transcript.replacingOccurrences(of: "금요일까지 ", with: "")
        shorter.fitLabels(to: cut, at: later)
        precondition(shorter.labels?.transcript == cut && shorter.labels?.speaker(1)?.name == "Mina")
        precondition(!String(decoding: shorter.data, as: UTF8.self).contains("금요일까지"))
        shorter.fitLabels(to: whole.transcript, from: record, at: later)
        precondition(shorter.labels == whole && shorter.summarySpeakers == record.summarySpeakers)
        shorter.fitLabels(to: " \n", at: later)
        precondition(shorter.labels == nil && !String(decoding: shorter.data, as: UTF8.self).contains("회의"))

        shorter.fitLabels(to: whole.transcript, from: record, at: later)
        precondition(shorter.labels == whole && shorter.summarySpeakers == record.summarySpeakers,
                     "undone, the summary isn't out of date")

        // Deleted ones stay deleted, and their names aren't kept.
        var deleted = record
        deleted.setLabels(nil, at: later)
        precondition(deleted.labels == nil && deleted.merged(with: record).labels == nil)
        precondition(deleted.summarySpeakers == [] && !String(decoding: deleted.data, as: UTF8.self).contains("Mina"))

        // A newer format, or one from a newer build: kept, not shown.
        let newer = #"{"labels":{"at":9000000,"json":"{\"version\":2}"},"more":{"at":9000000,"json":"1"}}"#
        let kept = record.merged(with: NoteSpeakerRecord(data: Data(newer.utf8))!)
        precondition(kept.labels == nil && kept.summarySpeakers == record.summarySpeakers)
        let text = String(decoding: kept.data, as: UTF8.self)
        precondition(text.contains("more") && text.contains(#"\"version\":2"#))
    }

    static func testDisplayTurns() {
        let labels = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        let turns = labels.displayTurns()
        precondition(turns.map(\.text) == labels.turnTexts.map(\.text) && turns.allSatisfy { $0.highlight == nil })
        // A quote over two turns is marked in both.
        let length = labels.turns[0].length
        let marked = labels.displayTurns(highlighting: NSRange(location: length - 4, length: 8))
        precondition(marked[0].highlight != nil && marked[1].highlight?.location == 0 && marked[2].highlight == nil)
        precondition(labels.turn(atTime: labels.turns[1].start)?.id == labels.turns[1].id)
        precondition(labels.turn(atTime: -1) == nil)
    }

    static func testActions() {
        precondition(NoteSpeakerCommand.menu(isHidden: false) == [[.edit, .findAgain], [.hide, .delete]])
        precondition(NoteSpeakerCommand.menu(isHidden: true)[1] == [.show, .delete])
        precondition(NoteSpeakerCommand.editUnavailableKey(isHidden: false, hasLabelsShown: true, isFitting: false) == nil)
        func reason(_ supported: Bool = true, _ text: Bool = true, _ works: Bool = false, _ language: Bool = true, _ audio: Bool = true) -> NoteSpeakersUnavailable? {
            .reason(isSupported: supported, hasTranscript: text, isWorkRunning: works, supportsLanguage: language, hasRecording: audio)
        }
        precondition(reason() == nil && reason(false, false) == .device && reason(true, false, true) == .noTranscript)
        precondition(reason(true, true, true) == .workRunning && reason(true, true, false, false) == .language)
        precondition(reason(true, true, false, true, false) == .noRecording)
        precondition(NoteSpeakerConfirmation.delete.messageKey(isSyncing: true).contains("all your devices"))
        precondition(!NoteSpeakerConfirmation.delete.messageKey(isSyncing: false).contains("all your devices"))
    }

    static func testNameSuggestions() {
        typealias Suggestions = NoteSpeakerNameSuggestions
        func item(_ name: String) -> Suggestions.Item { .init(name: name, detail: nil) }
        let both = Suggestions(attendees: [item("Alice"), item("Bob")], recent: [item("Alan"), item("Bob")])
        precondition(both.matching("", unchanged: false)?.items.map(\.name) == ["Alice", "Bob"], "attendees first")
        precondition(both.matching("al", unchanged: false)?.items.map(\.name) == ["Alice", "Alan"])
        precondition(both.matching("bob", unchanged: false)?.items.count == 1, "a name in both shows once")
        precondition(both.matching("Alice", unchanged: false) == nil, "nothing to offer for a whole name")
        precondition(both.isUnlisted("Carol") && !both.isUnlisted("Alan") && !both.isUnlisted(" "))
        let recentOnly = Suggestions(attendees: [], recent: [item("Alan")])
        precondition(recentOnly.matching("", unchanged: false)?.titleKey == "Recently Used Names")
        precondition(!recentOnly.isUnlisted("Carol"), "no attendee list to be missing from")

        // Many recent names: a few show, and typing finds the others.
        let many = Suggestions(attendees: [], recent: (1...20).map { item("Name \($0)") })
        precondition(many.matching("", unchanged: false)?.items.map(\.name) == (1...5).map { "Name \($0)" })
        precondition(many.matching("name 17", unchanged: false)?.items.map(\.name) == ["Name 17"])

        // From other notes, the latest first, each name once.
        let base = labels(meeting.map(\.1).joined(separator: " "), timeline(meeting))
        func note(_ names: [String]) -> (noteID: UUID, labels: NoteSpeakerLabels) {
            var labels = base
            for (index, name) in names.enumerated() { labels.rename(index + 1, to: name) }
            return (UUID(), labels)
        }
        let notes = [note(["Mina"]), note(["Joon", "Mina"])]
        let names = Suggestions.recentNames(in: notes)
        precondition(names.map(\.name) == ["Mina", "Joon"] && names[0].noteID == notes[0].noteID)
        var read = 0
        let endless = (0..<1_000).lazy.map { index in
            read += 1
            return note(["A\(index)", "B\(index)"])
        }
        precondition(Suggestions.recentNames(in: endless).count == 50 && read < 60, "stops once it has enough")
    }

    /// An hour of talk with many differences stays correct and quick.
    static func testLongTranscripts() {
        var generator = SystemRandomNumberGenerator()
        let syllables = Array("가나다라마바사아자차카타파하거너더러머버서어저처커터퍼허고노도로모보소오조초코토포호")
        func word() -> String { String((0..<Int.random(in: 2...5, using: &generator)).map { _ in syllables.randomElement(using: &generator)! }) }
        var runs: [(Int, String)] = []
        for index in 0..<400 { runs.append((index % 4, (0..<20).map { _ in word() }.joined(separator: " "))) }
        // One word in ten is heard differently.
        let transcript = runs.map { run in
            run.1.split(separator: " ").map { Int.random(in: 0..<10, using: &generator) == 0 ? word() : String($0) }.joined(separator: " ")
        }.joined(separator: " ")
        let start = Date()
        let labels = labels(transcript, timeline(runs))
        let expected = runs.flatMap { run in run.1.split(separator: " ").map { _ in run.0 + 1 } }
        var found: [Int] = []
        for (turn, text) in labels.turnTexts { found += text.split(separator: " ").map { _ in turn.speaker ?? 0 } }
        precondition(found.count == expected.count)
        let right = zip(found, expected).filter { $0 == $1 }.count
        precondition(Double(right) / Double(expected.count) > 0.97, "\(right) of \(expected.count)")
        precondition(Date().timeIntervalSince(start) < 20, "took \(Date().timeIntervalSince(start)) s")
    }
}

private extension SpeakerTimeline {
    /// Each word and segment twice as long.
    func longer() -> SpeakerTimeline {
        SpeakerTimeline(
            duration: duration * 2,
            segments: segments.map { .init(start: $0.start * 2, end: $0.end * 2, speaker: $0.speaker) },
            words: words.map { .init(text: $0.text, start: $0.start * 2, end: $0.end * 2) })
    }
}
