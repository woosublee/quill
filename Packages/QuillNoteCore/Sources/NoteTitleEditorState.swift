import Foundation

/// A title the title field asks its app to save (#697). The app saves
/// `title` (nil clears the person's title) for `noteID`, then passes the same
/// commit to `NoteTitleEditorState.complete(_:)`.
public struct NoteTitleCommit<NoteID: Equatable & Sendable>: Equatable, Sendable {
    public let noteID: NoteID
    public let title: String?

    fileprivate let attemptID: UUID

    public init(noteID: NoteID, title: String?) {
        self.noteID = noteID
        self.title = title
        attemptID = UUID()
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.noteID == rhs.noteID && lhs.title == rhs.title
    }
}

private struct PendingTitleCommit: Equatable, Sendable {
    let title: String?
    let attemptID: UUID
}

/// What a note's title field shows and when it saves, the same on both apps
/// (#697). Each app draws its own field and decides when to commit: the Mac
/// half a second after typing stops, the iPhone when editing ends.
///
/// - A saved title reads as one line (`NoteTitleText`), so an old title with
///   line breaks isn't written back unless the person changes it (#355).
/// - A title changed elsewhere (another device, a calendar title) replaces
///   the draft only while the draft has no edit of its own; a draft that
///   already reads as the new title just takes it as saved.
/// - A commit waiting to be saved isn't asked for twice.
public struct NoteTitleEditorState<NoteID: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var noteID: NoteID
    public private(set) var persistedTitle: String?
    public var draft: String

    private var pendingCommit: PendingTitleCommit?

    public init(noteID: NoteID, title: String?) {
        self.noteID = noteID
        persistedTitle = NoteTitleText.oneLine(title)
        draft = persistedTitle ?? ""
        pendingCommit = nil
    }

    /// The note's saved title changed, or another note opened in the same field.
    public mutating func synchronize(noteID: NoteID, title: String?) {
        let normalizedTitle = NoteTitleText.oneLine(title)
        guard noteID == self.noteID else {
            self.noteID = noteID
            persistedTitle = normalizedTitle
            draft = normalizedTitle ?? ""
            pendingCommit = nil
            return
        }

        let normalizedDraft = NoteTitleText.oneLine(draft)
        if normalizedDraft == persistedTitle {
            persistedTitle = normalizedTitle
            draft = normalizedTitle ?? ""
            pendingCommit = nil
        } else if normalizedDraft == normalizedTitle {
            persistedTitle = normalizedTitle
            pendingCommit = nil
        } else {
            // The draft keeps its edit, but what is saved is now this title:
            // editing back to the old one still saves it.
            persistedTitle = normalizedTitle
        }
    }

    /// Like `synchronize(noteID:title:)`, and when another note opens while
    /// the field is being edited, returns the commit for the note it leaves.
    public mutating func synchronize(
        noteID: NoteID,
        title: String?,
        currentEditorIsFocused: Bool
    ) -> NoteTitleCommit<NoteID>? {
        guard noteID != self.noteID else {
            synchronize(noteID: noteID, title: title)
            return nil
        }

        let commit = currentEditorIsFocused ? commit() : nil
        synchronize(noteID: noteID, title: title)
        return commit
    }

    /// The commit for the draft, or nil when there is nothing new to save.
    /// `tidiesDraft` shows the draft as it will be saved (one line, trimmed);
    /// pass false while typing goes on, so a space just typed stays.
    public mutating func commit(tidiesDraft: Bool = true) -> NoteTitleCommit<NoteID>? {
        let normalizedDraft = NoteTitleText.oneLine(draft)
        if tidiesDraft {
            draft = normalizedDraft ?? ""
        }
        if let pendingCommit, pendingCommit.title == normalizedDraft {
            return nil
        }
        guard normalizedDraft != persistedTitle || pendingCommit != nil else {
            return nil
        }

        let commit = NoteTitleCommit(noteID: noteID, title: normalizedDraft)
        pendingCommit = PendingTitleCommit(
            title: normalizedDraft,
            attemptID: commit.attemptID
        )
        return commit
    }

    /// The app finished saving `commit`.
    public mutating func complete(_ commit: NoteTitleCommit<NoteID>) {
        guard commit.noteID == noteID,
              pendingCommit?.attemptID == commit.attemptID else {
            return
        }
        pendingCommit = nil
    }
}
