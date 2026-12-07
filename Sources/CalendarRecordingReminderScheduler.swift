import Foundation
import QuillNoteCore
import UserNotifications

struct CalendarRecordingReminderNotificationAction: Equatable {
    let identifier: String
    let reminderGroupIdentifier: String?
}

@MainActor
protocol CalendarRecordingReminderNotificationManaging: AnyObject {
    func canShowAlerts() async -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func pendingNotificationRequestIdentifiers() async -> [String]
    /// The payload of each pending request, by identifier.
    func pendingNotificationRequestUserInfo() async -> [String: [AnyHashable: Any]]
    func deliveredNotificationRequestIdentifiers() async -> [String]
    func sendImmediateNotification(_ request: UNNotificationRequest) async -> Bool
}

typealias CalendarRecordingReminderPresentedHandler = (CalendarRecordingReminderSchedule) -> Void

@MainActor
protocol CalendarRecordingReminderInAppPresenting: AnyObject {
    func presentCalendarRecordingReminder(
        _ schedule: CalendarRecordingReminderSchedule,
        onPresented: @escaping CalendarRecordingReminderPresentedHandler
    ) async -> Bool
}

extension AppNotificationManager: CalendarRecordingReminderNotificationManaging {}

/// Events for a reminder refresh, and the calendars that couldn't be read
/// this time: their reminders already scheduled are kept as they are
/// (#929).
struct CalendarReminderEvents: ExpressibleByArrayLiteral {
    let events: [CalendarEvent]
    let keptCalendarIDs: Set<String>

    init(events: [CalendarEvent], keptCalendarIDs: Set<String> = []) {
        self.events = events
        self.keptCalendarIDs = keptCalendarIDs
    }

    init(arrayLiteral elements: CalendarEvent...) {
        self.init(events: elements)
    }
}

@MainActor
final class CalendarRecordingReminderScheduler {
    /// `reusesCachedEvents`: only a local source (Apple Calendar) changed,
    /// so events cached by an earlier refresh may be reused.
    typealias EventProvider = (_ timeMin: Date, _ timeMax: Date, _ reusesCachedEvents: Bool) async throws -> CalendarReminderEvents

    nonisolated static let notificationIdentifierPrefix = CalendarRecordingReminderPlanner.identifierPrefix
    nonisolated static let notificationCategoryIdentifier = "calendar-recording-reminder"
    nonisolated static let defaultLeadMinutes = CalendarRecordingReminderPlanner.defaultLeadMinutes
    nonisolated static let defaultRefreshIntervalMinutes = 15
    nonisolated static let leadMinuteOptions = CalendarRecordingReminderPlanner.leadMinuteOptions
    nonisolated static let refreshIntervalMinuteOptions = [5, 15, 30, 60]
    nonisolated static let scheduleWindow: TimeInterval = 24 * 60 * 60
    nonisolated static let startedMeetingGracePeriod = CalendarRecordingReminderPlanner.startedMeetingGracePeriod
    nonisolated static let localNotificationFallbackDelay: TimeInterval = 2

    private let notificationManager: CalendarRecordingReminderNotificationManaging
    private weak var inAppPresenter: CalendarRecordingReminderInAppPresenting?
    private let eventProvider: EventProvider

    private var refreshTimer: Timer?
    /// What the running timer refreshes with, so a reuse with the same
    /// settings leaves it running.
    private var timerSettings: (leadMinutes: [Int], interval: TimeInterval)?
    private var refreshTask: Task<Void, Never>?
    /// A refresh that must fetch fresh events hasn't finished; a reuse
    /// requested meanwhile fetches fresh too.
    private var isFreshRefreshPending = false
    private var refreshID = 0
    private var cleanupTask: Task<Void, Never>?
    private var inAppTimers: [String: Timer] = [:]
    /// What each in-app timer shows, so a kept one can be armed again.
    private var inAppTimerSchedules: [String: CalendarRecordingReminderSchedule] = [:]
    /// Every reminder planned and still held, so a kept one can be compared
    /// with the meetings planned now (#929).
    private var knownSchedules: [String: CalendarRecordingReminderSchedule] = [:]
    private var generation = 0
    private var isStarted = false
    private var notifiedReminderIdentifiers: Set<String> = []
    private var externallyHandledReminderIdentifiers: Set<String> = []
    private var externallyHandledReminderGroupIdentifiers: Set<String> = []

    init(
        notificationManager: CalendarRecordingReminderNotificationManaging,
        inAppPresenter: CalendarRecordingReminderInAppPresenting? = nil,
        eventProvider: @escaping EventProvider
    ) {
        self.notificationManager = notificationManager
        self.inAppPresenter = inAppPresenter
        self.eventProvider = eventProvider
    }

    func start(leadMinutes: [Int], refreshIntervalMinutes: Int, reusesCachedEvents: Bool = false) {
        let normalizedLeadMinuteValues = Self.normalizedLeadMinutes(leadMinutes)
        generation += 1
        cleanupTask?.cancel()
        cleanupTask = nil
        isStarted = true
        scheduleRefresh(
            leadMinutes: normalizedLeadMinuteValues,
            reusesCachedEvents: reusesCachedEvents && !isFreshRefreshPending
        )
        let interval = TimeInterval(Self.normalizedRefreshIntervalMinutes(refreshIntervalMinutes) * 60)
        // A refresh that reuses cached events fetched nothing new, so it
        // doesn't push the next fresh fetch back (#491).
        if reusesCachedEvents, refreshTimer != nil,
           let timerSettings,
           timerSettings.leadMinutes == normalizedLeadMinuteValues,
           timerSettings.interval == interval {
            return
        }
        stopTimer()
        timerSettings = (normalizedLeadMinuteValues, interval)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleRefresh(leadMinutes: normalizedLeadMinuteValues)
            }
        }
    }

    func stop() {
        generation += 1
        let stopGeneration = generation
        isStarted = false
        isFreshRefreshPending = false
        stopTimer()
        invalidateInAppTimers()
        refreshTask?.cancel()
        refreshTask = nil
        cleanupTask?.cancel()
        cleanupTask = Task { [weak self] in
            guard let self else { return }
            let identifiers = await Self.pendingCalendarReminderIdentifiers(notificationManager: notificationManager)
            guard !Task.isCancelled, self.generation == stopGeneration else { return }
            notificationManager.removePendingNotificationRequests(withIdentifiers: identifiers)
        }
    }

    @discardableResult
    func rescheduleNow(leadMinutes: [Int]) async throws -> Int {
        let refreshGeneration = generation
        return try await refresh(leadMinutes: leadMinutes, generation: refreshGeneration, requiresStarted: false)
    }

    /// A refresh that fetches fresh events hasn't finished yet.
    var isFreshRefreshInFlight: Bool {
        isFreshRefreshPending
    }

    func refreshTimerFireDate() -> Date? {
        refreshTimer?.fireDate
    }

    func pendingInAppReminderFireDates() -> [Date] {
        inAppTimers.values.map(\.fireDate).sorted()
    }

    func markReminderHandledExternally(identifier: String, reminderGroupIdentifier: String?) {
        externallyHandledReminderIdentifiers.insert(identifier)
        if let reminderGroupIdentifier {
            externallyHandledReminderGroupIdentifiers.insert(reminderGroupIdentifier)
        }
        inAppTimers[identifier]?.invalidate()
        inAppTimers.removeValue(forKey: identifier)
        inAppTimerSchedules.removeValue(forKey: identifier)
        notificationManager.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    private func stopTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        timerSettings = nil
    }

    private func scheduleRefresh(leadMinutes: [Int], reusesCachedEvents: Bool = false) {
        refreshTask?.cancel()
        let refreshGeneration = generation
        if !reusesCachedEvents { isFreshRefreshPending = true }
        refreshID += 1
        let id = refreshID
        refreshTask = Task {
            do {
                _ = try await refresh(
                    leadMinutes: leadMinutes,
                    generation: refreshGeneration,
                    reusesCachedEvents: reusesCachedEvents
                )
            } catch is CancellationError {
            } catch {
            }
            if refreshID == id { isFreshRefreshPending = false }
        }
    }

    @discardableResult
    private func refresh(
        leadMinutes: [Int],
        generation refreshGeneration: Int,
        requiresStarted: Bool = true,
        reusesCachedEvents: Bool = false
    ) async throws -> Int {
        let canShowAlerts = await notificationManager.canShowAlerts()
        guard canShowAlerts || inAppPresenter != nil else { return 0 }
        try Task.checkCancellation()
        guard generation == refreshGeneration else { return 0 }
        guard !requiresStarted || isStarted else { return 0 }
        let now = Date()
        let fetched = try await eventProvider(now, now.addingTimeInterval(Self.scheduleWindow), reusesCachedEvents)
        let events = fetched.events
        try Task.checkCancellation()
        guard generation == refreshGeneration else { return 0 }
        guard !requiresStarted || isStarted else { return 0 }
        let plan = Self.reminderPlan(
            for: events,
            leadMinutes: leadMinutes,
            now: now,
            calendar: .current
        )
        try Task.checkCancellation()
        guard generation == refreshGeneration else { return 0 }
        guard !requiresStarted || isStarted else { return 0 }
        return try await replacePendingNotifications(
            plan: plan,
            keptCalendarIDs: fetched.keptCalendarIDs,
            calendar: .current,
            generation: refreshGeneration,
            canShowAlerts: canShowAlerts
        )
    }

    private func replacePendingNotifications(
        plan: CalendarRecordingReminderPlan,
        keptCalendarIDs: Set<String>,
        calendar: Calendar,
        generation refreshGeneration: Int,
        canShowAlerts: Bool
    ) async throws -> Int {
        let pendingIDs = Set(await Self.pendingCalendarReminderIdentifiers(notificationManager: notificationManager))
        try Task.checkCancellation()
        guard generation == refreshGeneration else { return 0 }
        let deliveredIDs = Set(await notificationManager.deliveredNotificationRequestIdentifiers())
            .filter(Self.isCalendarReminderIdentifier)
        try Task.checkCancellation()
        guard generation == refreshGeneration else { return 0 }
        // What each kept reminder was for: the schedules this scheduler
        // made, and for the rest (from before a relaunch, or left by a
        // failed add) the meeting saved with the pending request.
        var keptMeetings = knownSchedules.mapValues { KeptMeeting(event: $0.event, hasEnd: true) }
        if !keptCalendarIDs.isEmpty {
            let payloads = await notificationManager.pendingNotificationRequestUserInfo()
            try Task.checkCancellation()
            guard generation == refreshGeneration else { return 0 }
            for (identifier, userInfo) in payloads where keptMeetings[identifier] == nil {
                keptMeetings[identifier] = Self.reminderMeeting(from: userInfo)
            }
        }
        let plannedSchedules = plan.scheduled + plan.immediate
        let planIDs = Set(plannedSchedules.map(\.identifier))
        let planGroupIDs = Set(plannedSchedules.map(\.reminderGroupIdentifier))
        // A reminder from a calendar that couldn't be read is kept, unless
        // the same meeting is planned now from another calendar (#929).
        let isKept = { [keptMeetings] (identifier: String) -> Bool in
            guard !planIDs.contains(identifier),
                  Self.isReminder(identifier, inAnyOf: keptCalendarIDs) else { return false }
            guard let kept = keptMeetings[identifier] else { return true }
            return !plannedSchedules.contains { kept.isSame(as: $0.event) }
        }
        let isKeptGroup = { (group: String?) -> Bool in
            guard let group else { return false }
            return keptCalendarIDs.contains { group.hasPrefix("\($0):") }
        }
        externallyHandledReminderIdentifiers = externallyHandledReminderIdentifiers.filter { planIDs.contains($0) || isKept($0) }
        externallyHandledReminderGroupIdentifiers = externallyHandledReminderGroupIdentifiers.filter { planGroupIDs.contains($0) || isKeptGroup($0) }
        let externallyHandledIDs = Set(plannedSchedules
            .filter(isExternallyHandled)
            .map(\.identifier))
        let keptTimerIDs = Set(inAppTimerSchedules.keys.filter(isKept))
        cancelStaleInAppTimers(keeping: planIDs.subtracting(externallyHandledIDs).union(keptTimerIDs))
        // A kept timer belongs to an older generation and would not fire,
        // or came due while this refresh ran; arm it again under this one.
        let now = Date()
        for identifier in keptTimerIDs {
            if let schedule = inAppTimerSchedules[identifier], schedule.event.end > now {
                scheduleInAppTimer(for: schedule, generation: refreshGeneration)
            }
        }
        notifiedReminderIdentifiers = notifiedReminderIdentifiers.filter { planIDs.contains($0) || isKept($0) }
        let immediateNotifiedIDs = deliveredIDs.union(notifiedReminderIdentifiers)
        let scheduledIDs = Set(plan.scheduled.map(\.identifier))
        let immediateIDs = Set(plan.immediate.map(\.identifier))
        var pendingToRemove = pendingIDs.subtracting(scheduledIDs).subtracting(immediateIDs)
            .filter { !isKept($0) }
        knownSchedules = knownSchedules.filter { isKept($0.key) }
        for schedule in plannedSchedules {
            knownSchedules[schedule.identifier] = schedule
        }
        pendingToRemove.formUnion(pendingIDs.intersection(externallyHandledIDs))
        try Task.checkCancellation()
        guard generation == refreshGeneration else { return 0 }

        var deliveredCount = 0
        var didFailImmediate = false
        for schedule in plan.immediate where !immediateNotifiedIDs.contains(schedule.identifier) && !isExternallyHandled(schedule) {
            try Task.checkCancellation()
            guard generation == refreshGeneration else { return deliveredCount }
            if await presentInApp(schedule) {
                try Task.checkCancellation()
                guard generation == refreshGeneration else { return deliveredCount }
                deliveredCount += 1
                continue
            }
            if canShowAlerts, await notificationManager.sendImmediateNotification(Self.notificationRequest(for: schedule, calendar: calendar)) {
                try Task.checkCancellation()
                guard generation == refreshGeneration else { return deliveredCount }
                notifiedReminderIdentifiers.insert(schedule.identifier)
                if pendingIDs.contains(schedule.identifier) {
                    pendingToRemove.insert(schedule.identifier)
                }
                deliveredCount += 1
            } else {
                didFailImmediate = true
            }
        }
        // A kept calendar's reminder stays until what replaced it was shown.
        if didFailImmediate {
            pendingToRemove = pendingToRemove.filter { !Self.isReminder($0, inAnyOf: keptCalendarIDs) }
        }

        var scheduledCount = 0
        var didFailScheduledAdd = false
        for schedule in plan.scheduled where !deliveredIDs.contains(schedule.identifier) && !isExternallyHandled(schedule) {
            try Task.checkCancellation()
            guard generation == refreshGeneration else { return deliveredCount + scheduledCount }
            do {
                if canShowAlerts {
                    try await notificationManager.add(Self.notificationRequest(
                        for: schedule,
                        calendar: calendar,
                        scheduledDelay: inAppPresenter == nil ? 0 : Self.localNotificationFallbackDelay
                    ))
                }
                scheduleInAppTimer(for: schedule, generation: refreshGeneration)
                scheduledCount += 1
            } catch {
                didFailScheduledAdd = true
            }
        }

        try Task.checkCancellation()
        guard generation == refreshGeneration else { return deliveredCount + scheduledCount }
        if !didFailScheduledAdd && !pendingToRemove.isEmpty {
            notificationManager.removePendingNotificationRequests(withIdentifiers: Array(pendingToRemove))
        }
        return deliveredCount + scheduledCount
    }

    private func presentInApp(_ schedule: CalendarRecordingReminderSchedule) async -> Bool {
        guard let inAppPresenter else { return false }
        return await inAppPresenter.presentCalendarRecordingReminder(schedule) { [weak self] presentedSchedule in
            guard let self else { return }
            self.notifiedReminderIdentifiers.insert(presentedSchedule.identifier)
            self.notificationManager.removePendingNotificationRequests(withIdentifiers: [presentedSchedule.identifier])
        }
    }

    private func isExternallyHandled(_ schedule: CalendarRecordingReminderSchedule) -> Bool {
        externallyHandledReminderIdentifiers.contains(schedule.identifier)
            || externallyHandledReminderGroupIdentifiers.contains(schedule.reminderGroupIdentifier)
    }

    private func scheduleInAppTimer(for schedule: CalendarRecordingReminderSchedule, generation timerGeneration: Int) {
        guard inAppPresenter != nil else { return }
        inAppTimers[schedule.identifier]?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: max(0, schedule.fireDate.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.fireInAppReminder(schedule, generation: timerGeneration)
            }
        }
        inAppTimers[schedule.identifier] = timer
        inAppTimerSchedules[schedule.identifier] = schedule
    }

    private func cancelStaleInAppTimers(keeping identifiers: Set<String>) {
        for identifier in Set(inAppTimers.keys).union(inAppTimerSchedules.keys) where !identifiers.contains(identifier) {
            inAppTimers[identifier]?.invalidate()
            inAppTimers.removeValue(forKey: identifier)
            inAppTimerSchedules.removeValue(forKey: identifier)
        }
    }

    private func invalidateInAppTimers() {
        for timer in inAppTimers.values {
            timer.invalidate()
        }
        inAppTimers.removeAll()
        inAppTimerSchedules.removeAll()
        knownSchedules.removeAll()
    }

    private func fireInAppReminder(_ schedule: CalendarRecordingReminderSchedule, generation timerGeneration: Int) async {
        inAppTimers[schedule.identifier]?.invalidate()
        inAppTimers.removeValue(forKey: schedule.identifier)
        // Out of date: the schedule stays so the refresh now running can
        // arm it again if its calendar is kept (#929).
        guard generation == timerGeneration, isStarted else { return }
        inAppTimerSchedules.removeValue(forKey: schedule.identifier)
        let deliveredIDs = await notificationManager.deliveredNotificationRequestIdentifiers()
        guard !deliveredIDs.contains(schedule.identifier) else { return }
        guard await presentInApp(schedule) else { return }
    }

    private static func notificationRequest(
        for schedule: CalendarRecordingReminderSchedule,
        calendar: Calendar,
        scheduledDelay: TimeInterval = 0
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notificationTitle(
            for: schedule,
            now: schedule.delivery == .scheduled ? schedule.fireDate : Date()
        )
        content.body = notificationBody(for: schedule.event)
        content.sound = .default
        content.categoryIdentifier = notificationCategoryIdentifier
        content.userInfo = [
            "calendarID": schedule.event.calendarID,
            "eventID": schedule.event.id,
            "eventTitle": schedule.event.title,
            "eventStart": schedule.event.start.timeIntervalSince1970,
            "eventEnd": schedule.event.end.timeIntervalSince1970,
            "eventIsAllDay": schedule.event.isAllDay,
        ]
        let trigger: UNNotificationTrigger?
        switch schedule.delivery {
        case .scheduled:
            let notificationFireDate = schedule.fireDate.addingTimeInterval(scheduledDelay)
            trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: notificationFireDate),
                repeats: false
            )
        case .immediate:
            trigger = nil
        }
        return UNNotificationRequest(identifier: schedule.identifier, content: content, trigger: trigger)
    }

    private static func pendingCalendarReminderIdentifiers(notificationManager: CalendarRecordingReminderNotificationManaging) async -> [String] {
        calendarReminderIdentifiers(in: await notificationManager.pendingNotificationRequestIdentifiers())
    }

    nonisolated static func schedules(
        for events: [CalendarEvent],
        leadMinutes: [Int],
        now: Date,
        calendar: Calendar
    ) -> [CalendarRecordingReminderSchedule] {
        reminderPlan(for: events, leadMinutes: leadMinutes, now: now, calendar: calendar).scheduled
    }

    nonisolated static func reminderPlan(
        for events: [CalendarEvent],
        leadMinutes: [Int],
        now: Date,
        calendar: Calendar
    ) -> CalendarRecordingReminderPlan {
        CalendarRecordingReminderPlanner.plan(for: events, leadMinutes: leadMinutes, now: now)
    }

    nonisolated static func leadTimeOptionTitle(_ minutes: Int) -> String {
        leadTimeOptionTitle(
            minutes,
            language: preferredLocalizedStringLanguage(),
            bundle: .main
        )
    }

    nonisolated static func leadTimeOptionTitle(
        _ minutes: Int,
        language: String,
        bundle: Bundle
    ) -> String {
        localizedCatalogFormat(
            "%@ min before",
            String(minutes),
            language: language,
            bundle: bundle
        )
    }

    nonisolated static func notificationTitle(for schedule: CalendarRecordingReminderSchedule, now: Date) -> String {
        notificationTitle(for: schedule, now: now, language: preferredLocalizedStringLanguage(), bundle: .main)
    }

    nonisolated static func notificationTitle(for schedule: CalendarRecordingReminderSchedule, now: Date, language: String, bundle: Bundle) -> String {
        let minutesUntilStart = Int(ceil(schedule.event.start.timeIntervalSince(now) / 60))
        if minutesUntilStart > 1 {
            return String(format: localizedCatalogString("Meeting starts in %d minutes", language: language, bundle: bundle), minutesUntilStart)
        }
        if minutesUntilStart == 1 {
            return localizedCatalogString("Meeting starts in 1 minute", language: language, bundle: bundle)
        }
        if schedule.event.start > now {
            return localizedCatalogString("Meeting starts soon", language: language, bundle: bundle)
        }
        return localizedCatalogString("Meeting is starting now", language: language, bundle: bundle)
    }

    nonisolated static func notificationBody(for event: CalendarEvent) -> String {
        notificationBody(for: event, language: preferredLocalizedStringLanguage(), bundle: .main)
    }

    nonisolated static func notificationBody(for event: CalendarEvent, language: String, bundle: Bundle) -> String {
        String(format: localizedCatalogString("Tap to start recording: %@", language: language, bundle: bundle), event.title)
    }

    nonisolated static func isReminderEligible(_ event: CalendarEvent) -> Bool {
        CalendarRecordingReminderPlanner.isReminderEligible(event)
    }

    nonisolated static func notificationIdentifier(for event: CalendarEvent, leadMinutes: Int) -> String {
        CalendarRecordingReminderPlanner.identifier(for: event, leadMinutes: leadMinutes)
    }

    nonisolated static func reminderGroupIdentifier(for event: CalendarEvent) -> String {
        CalendarRecordingReminderPlanner.groupIdentifier(for: event)
    }

    /// A meeting a pending reminder was for, as far as comparing it with
    /// another calendar's needs.
    struct KeptMeeting {
        let event: CalendarEvent
        /// Older builds saved no end; such a meeting is compared by its
        /// title and start alone.
        let hasEnd: Bool

        /// The same meeting on another calendar.
        func isSame(as other: CalendarEvent) -> Bool {
            guard other.calendarID != event.calendarID else { return false }
            if hasEnd {
                return CalendarEventMerger.merge([[other], [event]]).count == 1
            }
            let normalized = { (title: String) in title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            return normalized(other.title) == normalized(event.title) && other.start == event.start
        }
    }

    nonisolated static func reminderMeeting(from userInfo: [AnyHashable: Any]) -> KeptMeeting? {
        guard let calendarID = userInfo["calendarID"] as? String,
              let eventID = userInfo["eventID"] as? String,
              let title = userInfo["eventTitle"] as? String,
              let start = timeIntervalValue(userInfo["eventStart"]) else { return nil }
        let end = timeIntervalValue(userInfo["eventEnd"])
        let event = CalendarEvent(
            id: eventID,
            calendarID: calendarID,
            title: title,
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end ?? start),
            isAllDay: userInfo["eventIsAllDay"] as? Bool ?? false,
            attendees: []
        )
        return KeptMeeting(event: event, hasEnd: end != nil)
    }

    nonisolated static func reminderGroupIdentifier(from userInfo: [AnyHashable: Any]) -> String? {
        guard let calendarID = userInfo["calendarID"] as? String,
              let eventID = userInfo["eventID"] as? String,
              let eventStart = timeIntervalValue(userInfo["eventStart"]),
              let startTimestamp = Int(exactly: eventStart.rounded()) else { return nil }
        return reminderGroupIdentifier(
            calendarID: calendarID,
            eventID: eventID,
            startTimestamp: startTimestamp
        )
    }

    private nonisolated static func reminderGroupIdentifier(calendarID: String, eventID: String, startTimestamp: Int) -> String {
        CalendarRecordingReminderPlanner.groupIdentifier(
            calendarID: calendarID,
            eventID: eventID,
            startTimestamp: startTimestamp
        )
    }

    /// Any number in userInfo arrives as NSNumber. A boolean does too, but it
    /// isn't a time (#673).
    private nonisolated static func timeIntervalValue(_ value: Any?) -> TimeInterval? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// Whether a reminder identifier belongs to one of the calendars. The
    /// whole calendar ID is matched, since it may contain ":".
    nonisolated static func isReminder(_ identifier: String, inAnyOf calendarIDs: Set<String>) -> Bool {
        calendarIDs.contains { identifier.hasPrefix("\(notificationIdentifierPrefix):\($0):") }
    }

    nonisolated static func isCalendarReminderIdentifier(_ identifier: String) -> Bool {
        CalendarRecordingReminderPlanner.isReminderIdentifier(identifier)
    }

    nonisolated static func calendarReminderIdentifiers(in identifiers: [String]) -> [String] {
        identifiers.filter(isCalendarReminderIdentifier)
    }

    nonisolated static func normalizedLeadMinutes(_ value: Int) -> Int {
        min(max(value, 1), 120)
    }

    nonisolated static func normalizedLeadMinuteOption(_ value: Int) -> Int {
        CalendarRecordingReminderPlanner.normalizedLeadMinuteOption(value)
    }

    nonisolated static func normalizedLeadMinutes(_ values: [Int]) -> [Int] {
        CalendarRecordingReminderPlanner.normalizedLeadMinutes(values)
    }

    nonisolated static func normalizedRefreshIntervalMinutes(_ value: Int) -> Int {
        refreshIntervalMinuteOptions.min { lhs, rhs in
            abs(lhs - value) < abs(rhs - value)
        } ?? defaultRefreshIntervalMinutes
    }
}
