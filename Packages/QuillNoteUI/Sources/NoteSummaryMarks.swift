import SwiftUI

/// What differs between two summaries, for the Keep/Use comparison (#992).
/// An item alike on both sides has its changed words marked; one that is new,
/// gone, or very different is marked whole.
public struct NoteSummaryMarks: Equatable, Sendable {
    /// One item as it's drawn. An action item has its owner and due date too.
    public struct Item: Equatable, Sendable {
        public let id: UUID
        public let text: String
        public let detail: String?

        public init(id: UUID, text: String, detail: String? = nil) {
            self.id = id
            self.text = text
            self.detail = detail
        }
    }

    struct Pieces: Equatable, Sendable {
        var text: [NoteTextChanges.Piece]?
        var detail: [NoteTextChanges.Piece]?
    }

    /// Only for items that differ.
    let current: [UUID: Pieces]
    let new: [UUID: Pieces]
    /// How many items differ; one changed on both sides is one.
    public let count: Int

    /// The marked words of an item's text, on either side.
    public func markedText(of item: UUID) -> [String] {
        ((current[item] ?? new[item])?.text ?? []).filter(\.isChanged).map(\.text)
    }

    /// The same for its detail line.
    public func markedDetail(of item: UUID) -> [String] {
        ((current[item] ?? new[item])?.detail ?? []).filter(\.isChanged).map(\.text)
    }

    /// - Parameters: each side's sections, in the same order.
    public static func between(_ current: [[Item]], and new: [[Item]]) -> NoteSummaryMarks {
        var currentPieces: [UUID: Pieces] = [:], newPieces: [UUID: Pieces] = [:], count = 0
        for index in 0..<max(current.count, new.count) {
            let before = index < current.count ? current[index] : []
            let after = index < new.count ? new[index] : []
            for (old, item) in pairs(before, after) {
                switch (old, item) {
                case let (old?, item?):
                    let text = changes(old.text, item.text), detail = changes(old.detail ?? "", item.detail ?? "", largestShare: 1)
                    guard text != nil || detail != nil else { continue }
                    currentPieces[old.id] = Pieces(text: text?.0, detail: detail?.0)
                    newPieces[item.id] = Pieces(text: text?.1, detail: detail?.1)
                case let (old?, nil):
                    currentPieces[old.id] = Pieces(text: whole(old.text), detail: old.detail.map(whole))
                case let (nil, item?):
                    newPieces[item.id] = Pieces(text: whole(item.text), detail: item.detail.map(whole))
                case (nil, nil):
                    continue
                }
                count += 1
            }
        }
        return NoteSummaryMarks(current: currentPieces, new: newPieces, count: count)
    }

    private static func whole(_ text: String) -> [NoteTextChanges.Piece] { [.init(text: text, isChanged: true)] }

    private static func isSame(_ a: String, _ b: String) -> Bool {
        a.split(whereSeparator: \.isWhitespace) == b.split(whereSeparator: \.isWhitespace)
    }

    /// Nil when the texts are the same. A detail line is so short that a new
    /// due date alone is most of it, so it's always compared word by word.
    private static func changes(
        _ old: String, _ new: String, largestShare: Double = NoteTextChanges.largestShare
    ) -> ([NoteTextChanges.Piece], [NoteTextChanges.Piece])? {
        guard !isSame(old, new) else { return nil }
        guard let found = NoteTextChanges.between(old, and: new, largestShare: largestShare)
        else { return (whole(old), whole(new)) }
        return (found.current, found.new)
    }

    /// Items that go together: the same in full first, then the same text,
    /// then the most alike in the section. The rest are alone.
    private static func pairs(_ before: [Item], _ after: [Item]) -> [(Item?, Item?)] {
        // A section with one text, the overview, is the same item however
        // much it changed.
        if before.count == 1, after.count == 1 { return [(before[0], after[0])] }
        var left = before, right = after
        var result: [(Item?, Item?)] = []
        func pairUp(where goTogether: (Item, Item) -> Bool) {
            left.removeAll { old in
                guard let match = right.firstIndex(where: { goTogether(old, $0) }) else { return false }
                result.append((old, right.remove(at: match)))
                return true
            }
        }
        pairUp { isSame($0.text, $1.text) && isSame($0.detail ?? "", $1.detail ?? "") }
        pairUp { isSame($0.text, $1.text) }

        var alike: [(old: Item, new: Item, likeness: Double)] = []
        for old in left {
            for new in right {
                if let likeness = likeness(old.text, new.text) { alike.append((old, new, likeness)) }
            }
        }
        for pair in alike.sorted(by: { $0.likeness > $1.likeness }) {
            guard left.contains(where: { $0.id == pair.old.id }),
                  right.contains(where: { $0.id == pair.new.id }) else { continue }
            left.removeAll { $0.id == pair.old.id }
            right.removeAll { $0.id == pair.new.id }
            result.append((pair.old, pair.new))
        }
        return result + left.map { ($0, nil) } + right.map { (nil, $0) }
    }

    /// How much of two texts is the same, up to 1. Nil when too little is.
    private static func likeness(_ old: String, _ new: String) -> Double? {
        NoteTextChanges.between(old, and: new).map { found in
            let same = (found.current + found.new).filter { !$0.isChanged }.reduce(0) { $0 + $1.text.count }
            return Double(same) / Double(old.count + new.count)
        }
    }
}

/// The marks of the side being drawn. Nil draws plain text.
private struct NoteSummaryMarksKey: EnvironmentKey {
    static let defaultValue: [UUID: NoteSummaryMarks.Pieces]? = nil
}

extension EnvironmentValues {
    fileprivate var noteSummaryMarks: [UUID: NoteSummaryMarks.Pieces]? {
        get { self[NoteSummaryMarksKey.self] }
        set { self[NoteSummaryMarksKey.self] = newValue }
    }
}

/// An item's text, or its detail line, with what changed marked. It takes the
/// style around it, like `Text`.
public struct NoteSummaryMarkedText: View {
    private let text: String
    private let item: UUID
    private let isDetail: Bool
    @Environment(\.noteSummaryMarks) private var marks

    public init(_ text: String, item: UUID, isDetail: Bool = false) {
        self.text = text
        self.item = item
        self.isDetail = isDetail
    }

    public var body: some View {
        let pieces = marks?[item]
        NoteMarkedText(text, pieces: isDetail ? pieces?.detail : pieces?.text)
    }
}

/// Two summaries to choose from (#262), on both apps. Each app draws a side
/// with `NoteSummaryMarkedText` where its items' text is.
public struct NoteSummaryComparison<Side: View, ChosenHeader: View>: View {
    private let labels: NoteComparisonLabels
    private let layout: NoteComparisonLayout
    private let current: [[NoteSummaryMarks.Item]]
    private let new: [[NoteSummaryMarks.Item]]
    private let landing: NoteComparisonLanding?
    private let actions: NoteComparisonActions
    private let chosenCurrentHeader: ChosenHeader
    private let side: (NoteComparisonSide, _ isChosen: Bool) -> Side

    @State private var found: Found?

    private struct Input: Equatable {
        let current: [[NoteSummaryMarks.Item]]
        let new: [[NoteSummaryMarks.Item]]
    }

    private struct Found {
        let input: Input
        let marks: NoteSummaryMarks
    }

    public init(
        labels: NoteComparisonLabels,
        layout: NoteComparisonLayout,
        current: [[NoteSummaryMarks.Item]],
        new: [[NoteSummaryMarks.Item]],
        landing: NoteComparisonLanding? = nil,
        actions: NoteComparisonActions,
        @ViewBuilder chosenCurrentHeader: () -> ChosenHeader,
        @ViewBuilder side: @escaping (NoteComparisonSide, _ isChosen: Bool) -> Side
    ) {
        self.labels = labels
        self.layout = layout
        self.current = current
        self.new = new
        self.landing = landing
        self.actions = actions
        self.chosenCurrentHeader = chosenCurrentHeader()
        self.side = side
    }

    public var body: some View {
        let input = Input(current: current, new: new)
        // Marks belong to the two summaries they were found in.
        let marks = found?.input == input ? found?.marks : nil
        NoteComparisonView(
            labels: labels,
            layout: layout,
            changeCount: marks?.count,
            landing: landing,
            actions: actions
        ) {
            chosenCurrentHeader
        } side: { which, isChosen, _ in
            side(which, isChosen)
                .environment(\.noteSummaryMarks, isChosen ? nil : which == .current ? marks?.current : marks?.new)
        }
        .task(id: input) {
            let marks = await Task.detached(priority: .userInitiated) {
                NoteSummaryMarks.between(input.current, and: input.new)
            }.value
            if !Task.isCancelled { found = Found(input: input, marks: marks) }
        }
    }
}
