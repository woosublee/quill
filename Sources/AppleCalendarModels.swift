import Foundation
import QuillNoteCore

/// Calendar access as Quill uses it. Write-only and restricted access count
/// as denied because Quill needs to read events.
enum AppleCalendarAuthorization: Equatable {
    case notDetermined
    case granted
    case denied
}

struct AppleCalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    /// The account in the Mac Calendar app, such as iCloud or Exchange.
    let sourceTitle: String
    /// The account's identity (`EKSource.sourceIdentifier`): two accounts
    /// with the same name are listed apart.
    let sourceID: String
    let colorHex: String?
}

/// One account's calendars in Settings, by the shared rule.
typealias AppleCalendarDisplayGroup = CalendarSourceGroup<AppleCalendarInfo>

extension Array where Element == AppleCalendarInfo {
    /// Groups calendars by account in the order the accounts first appear.
    func groupedBySource() -> [AppleCalendarDisplayGroup] {
        CalendarSourceGroup.grouping(self, account: \.sourceID, accountTitle: \.sourceTitle, title: \.title, id: \.id)
    }
}

enum AppleCalendarRowState: Equatable {
    case notConnected
    case needsAccess
    case connected(needsSelection: Bool)

    static func resolve(
        isEnabled: Bool,
        authorization: AppleCalendarAuthorization,
        selectedCount: Int
    ) -> AppleCalendarRowState {
        guard isEnabled else { return .notConnected }
        switch authorization {
        case .notDetermined:
            return .notConnected
        case .denied:
            return .needsAccess
        case .granted:
            return .connected(needsSelection: selectedCount == 0)
        }
    }
}

enum AppleCalendarSelection {
    /// Selected calendars the Mac Calendar app lists right now. Missing ones
    /// stay selected: a sync or a briefly disabled account can hide them.
    static func visible(_ selected: Set<String>, available: [AppleCalendarInfo]) -> [AppleCalendarInfo] {
        available.filter { selected.contains($0.id) }
    }
}

/// Text for a calendar source row: the selected calendar names beside the
/// source name, and the detail after its "Connected" label.
enum CalendarSelectionSummary {
    /// "(Personal, Work)" or "(Personal, Work and 2 more)"; `nil` when none
    /// is selected.
    static func names(_ names: [String], language: String = preferredLocalizedStringLanguage(), bundle: Bundle = .main) -> String? {
        switch names.count {
        case 0:
            return nil
        case 1, 2:
            return "(" + names.joined(separator: ", ") + ")"
        default:
            let shortened = localizedCatalogFormat(
                "%@, %@ and %lld more",
                names[0],
                names[1],
                Int64(names.count - 2),
                language: language,
                bundle: bundle
            )
            return "(" + shortened + ")"
        }
    }

    static func status(account: String?, hasSelection: Bool, checkedAt: Date?) -> String? {
        status(
            account: account,
            hasSelection: hasSelection,
            checkedTime: checkedAt.map { checkedTimeText($0) },
            language: preferredLocalizedStringLanguage(),
            bundle: .main
        )
    }

    /// The time alone for a check today; a check from another day shows
    /// its date too, so an old check doesn't read as today's.
    static func checkedTimeText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "Last checked 2:30 PM · account", or the selection hint when nothing
    /// is selected yet.
    static func status(account: String?, hasSelection: Bool, checkedTime: String?, language: String, bundle: Bundle) -> String? {
        var parts: [String] = []
        if !hasSelection {
            parts.append(localizedCatalogString("Choose calendars to use", language: language, bundle: bundle))
        } else if let checkedTime, !checkedTime.isEmpty {
            parts.append(localizedCatalogFormat("Last checked %@", checkedTime, language: language, bundle: bundle))
        }
        if let account = account?.trimmingCharacters(in: .whitespacesAndNewlines), !account.isEmpty {
            parts.append(account)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

enum CalendarEventCollection {
    struct Combined {
        let events: [CalendarEvent]
        /// The selected Google calendars no account could read: those of
        /// the accounts that failed, and those that failed in an account
        /// whose others were read.
        let failedGoogleCalendarIDs: Set<String>
    }

    /// Every Google account's events, in account order, then Apple's, with
    /// meetings that arrive twice kept once (the earlier source wins). An
    /// account that failed is left out; the call throws only when no
    /// source could be read (#929).
    static func combine(google: [GoogleAccountEventsResult], apple: [CalendarEvent]?) throws -> Combined {
        var groups: [[CalendarEvent]] = []
        var failedCalendarIDs = Set<String>()
        var readCalendarIDs = Set<String>()
        var firstError: Error?
        // Calendars some account read just now; saved events standing in
        // for an offline account give way there.
        let readNow = google.filter { !$0.isStandIn }.reduce(into: Set<String>()) { $0.formUnion($1.readCalendarIDs) }
        for account in google {
            switch account.result {
            case .success(let events):
                groups.append(account.isStandIn ? events.filter { !readNow.contains($0.calendarID) } : events)
                readCalendarIDs.formUnion(account.readCalendarIDs)
                failedCalendarIDs.formUnion(account.failedCalendarIDs)
            case .failure(let error):
                failedCalendarIDs.formUnion(account.selectedCalendarIDs)
                firstError = firstError ?? error
            }
        }
        if let apple {
            groups.append(apple)
        } else if groups.isEmpty, let firstError {
            throw firstError
        }
        return Combined(
            events: CalendarEventMerger.merge(groups),
            failedGoogleCalendarIDs: failedCalendarIDs.subtracting(readCalendarIDs)
        )
    }
}

enum CalendarReminderAvailability {
    /// Reminders and title matching need at least one source with selected
    /// calendars Quill can read.
    static func isAvailable(
        googleSelected: Int,
        appleRowState: AppleCalendarRowState,
        appleSelected: Int
    ) -> Bool {
        let apple = appleRowState == .connected(needsSelection: false) && appleSelected > 0
        return googleSelected > 0 || apple
    }
}

/// macOS does not list an app under Privacy & Security › Calendars after the
/// person chooses Don't Allow, and it never shows the prompt again. Resetting
/// only Quill's own Calendar decision lets Quill ask once more.
enum AppleCalendarAccessReset {
    static let executablePath = "/usr/bin/tccutil"

    static func arguments(bundleID: String?) -> [String]? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return ["reset", "Calendar", bundleID]
    }

    /// Runs off the main thread; returns whether tccutil succeeded.
    static func run(bundleID: String? = Bundle.main.bundleIdentifier) async -> Bool {
        guard let arguments = arguments(bundleID: bundleID) else { return false }
        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }
}

extension AppleCalendarAuthorization {
    /// macOS can keep reporting "not determined" in the same process after
    /// Quill resets its decision and the person declines again, so a
    /// declined request outranks that report.
    static func effective(reported: AppleCalendarAuthorization, lastRequestDeclined: Bool) -> AppleCalendarAuthorization {
        if reported == .notDetermined && lastRequestDeclined {
            return .denied
        }
        return reported
    }
}

enum GoogleCalendarAccount {
    /// The stored account email, or the primary calendar's ID (the account
    /// address) when an older connection saved no email.
    static func label(accountEmail: String?, calendars: [GoogleCalendarInfo]) -> String? {
        if let email = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            return email
        }
        return calendars.first(where: \.primary)?.id
    }
}

/// How a Google account's row reads in Settings (#929): the account as its
/// title, its selected calendars beside it, and Choose Calendars… standing
/// out while nothing is selected, as on the Apple row.
struct GoogleCalendarAccountRowPresentation: Equatable {
    let title: String
    let selectionNames: [String]
    let choosesCalendarsProminently: Bool

    init(account: GoogleCalendarAccountState, calendars: [GoogleCalendarInfo]) {
        // Product name for a connection that hasn't named its account yet.
        title = GoogleCalendarAccount.label(accountEmail: account.email, calendars: calendars) ?? "Google Calendar"
        let selected = account.selectedCalendarIDs
        selectionNames = calendars.filter { selected.contains($0.id) }.map(\.displayName)
        choosesCalendarsProminently = selected.isEmpty
    }
}

/// What the Google part of Calendar Connections shows (#929).
enum GoogleCalendarSectionLayout: Equatable {
    /// Today's single "Google Calendar · Not connected · Connect" row.
    case notConnected
    /// One row per account, then the signing-in row or Add Google Account….
    case accounts(showsPending: Bool, showsAddRow: Bool)

    static func make(accountCount: Int, isSigningIn: Bool) -> GoogleCalendarSectionLayout {
        guard accountCount > 0 || isSigningIn else { return .notConnected }
        return .accounts(showsPending: isSigningIn, showsAddRow: !isSigningIn)
    }
}

enum CalendarCheckTime {
    /// "Last checked" shows minutes, so updating more often only redraws
    /// views that observe app state.
    static func shouldUpdate(previous: Date?, now: Date) -> Bool {
        guard let previous else { return true }
        return Int(now.timeIntervalSince1970 / 60) != Int(previous.timeIntervalSince1970 / 60)
    }
}
