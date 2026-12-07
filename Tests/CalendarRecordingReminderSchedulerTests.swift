import Foundation
import UserNotifications
import QuillNoteCore

@main
struct CalendarRecordingReminderSchedulerTests {
    static func main() async throws {
        testLeadMinutesAffectFireDate()
        testBooleanEventStartIsNotATime()
        testMultipleLeadMinutesCreateMultipleSchedules()
        testPastReminderTimeForUpcomingMeetingBecomesImmediate()
        testRecentlyStartedMeetingBecomesImmediate()
        testMixedImmediateAndScheduledLeadTimesForSameEvent()
        testSkipsMeetingsStartedOutsideGracePeriod()
        testExcludesAllDayTitlelessInvalidAndSelfDeclinedEvents()
        testNotificationIdentifierIsStable()
        testNotificationIdentifierNormalizesUnsupportedLeadMinutes()
        testReminderGroupIdentifierIgnoresLeadMinutes()
        testCalendarReminderIdentifierFilteringUsesPrefix()
        testNotificationTitleDescribesRelativeStartTime()
        try testNotificationCopyLocalizesWrapperAndPreservesEventTitle()
        try testLeadTimeOptionTitleLocalizes()
        testNormalizesLeadMinutes()
        testNormalizesLeadMinuteSelections()
        testNormalizesRefreshIntervalMinutesToSupportedOptions()
        await testRescheduleReturnsSuccessfulNotificationCount()
        await testRescheduleKeepsStalePendingWhenScheduledAddFails()
        await testRescheduleSendsImmediateNotificationForPendingIdentifier()
        await testRescheduleRemovesStalePendingAfterScheduledAddSucceeds()
        await testImmediateReminderUsesInAppPresenterBeforeNotification()
        await testPresenterFailureFallsBackToImmediateNotification()
        await testShownInAppReminderRemovesOnlyMatchingPendingNotification()
        await testRefreshTellsTheProviderWhetherCachedEventsMayBeReused()
        await testReuseKeepsTheRefreshTimerRunning()
        await testAcceptedButNotYetShownReminderKeepsPendingNotificationUntilShown()
        await testImmediateReminderUsesInAppPresenterWhenAlertsAreUnavailable()
        await testScheduledReminderCreatesInAppTimerAndKeepsLocalFallback()
        await testScheduledReminderDelaysLocalFallbackPastInAppFireDate()
        await testExternallyHandledReminderSuppressesSameEventInAppPresentation()
        await testFailedCalendarsKeepTheirPendingReminders()
        await testKeptReminderStillGetsInAppTimer()
        await testKeptReminderFiresAfterANewSchedule()
        await testKeptCopyOfAMeetingAnotherCalendarCoversIsDropped()
        await testShownReminderStaysShownWhileItsCalendarIsKept()
        await testKeptReminderMissedDuringARefreshStillShows()
        await testKeptCopyFromBeforeARelaunchIsDropped()
        await testKeptCopyLeftByAFailedAddIsDropped()
        await testKeptCopyFromAnOlderBuildIsDropped()
        await testKeptCopyStaysWhenItsReplacementIsNotShown()
        print("CalendarRecordingReminderSchedulerTests passed")
    }

    /// #673: a boolean bridges to NSNumber and Double, but isn't a time.
    static func testBooleanEventStartIsNotATime() {
        let base: [AnyHashable: Any] = ["calendarID": "calendar-1", "eventID": "event-1"]
        var number = base
        number["eventStart"] = 1_800_000_000.4
        precondition(
            CalendarRecordingReminderScheduler.reminderGroupIdentifier(from: number) == "calendar-1:event-1:1800000000"
        )
        var boolean = base
        boolean["eventStart"] = true
        precondition(CalendarRecordingReminderScheduler.reminderGroupIdentifier(from: boolean) == nil)
        var nsBoolean = base
        nsBoolean["eventStart"] = NSNumber(value: false)
        precondition(CalendarRecordingReminderScheduler.reminderGroupIdentifier(from: nsBoolean) == nil)
        var huge = base
        huge["eventStart"] = 1e300
        precondition(CalendarRecordingReminderScheduler.reminderGroupIdentifier(from: huge) == nil, "too large to be a time")
    }

    private static func testLeadMinutesAffectFireDate() {
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(id: "meeting", start: 1_900, end: 2_200)

        let schedules = CalendarRecordingReminderScheduler.schedules(
            for: [event],
            leadMinutes: [10],
            now: now,
            calendar: .current
        )

        assert(schedules.count == 1)
        assert(schedules[0].fireDate == Date(timeIntervalSince1970: 1_300))
    }

    private static func testMultipleLeadMinutesCreateMultipleSchedules() {
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(calendarID: "calendar", id: "meeting", start: 4_600, end: 4_900)

        let schedules = CalendarRecordingReminderScheduler.schedules(
            for: [event],
            leadMinutes: [10, 30, 1],
            now: now,
            calendar: .current
        )

        assert(schedules.map { Int($0.fireDate.timeIntervalSince1970) } == [2_800, 4_000, 4_540])
        assert(schedules.map(\.identifier) == [
            "calendar-recording-reminder:calendar:meeting:4600:30",
            "calendar-recording-reminder:calendar:meeting:4600:10",
            "calendar-recording-reminder:calendar:meeting:4600:1",
        ])
    }

    private static func testPastReminderTimeForUpcomingMeetingBecomesImmediate() {
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(id: "soon", start: 1_100, end: 1_500)

        let plan = CalendarRecordingReminderScheduler.reminderPlan(
            for: [event],
            leadMinutes: [10],
            now: now,
            calendar: .current
        )

        assert(plan.scheduled.isEmpty)
        assert(plan.immediate.map { $0.event.id } == ["soon"])
    }

    private static func testRecentlyStartedMeetingBecomesImmediate() {
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(id: "started", start: 900, end: 1_500)

        let plan = CalendarRecordingReminderScheduler.reminderPlan(
            for: [event],
            leadMinutes: [10],
            now: now,
            calendar: .current
        )

        assert(plan.scheduled.isEmpty)
        assert(plan.immediate.map { $0.event.id } == ["started"])
    }

    private static func testMixedImmediateAndScheduledLeadTimesForSameEvent() {
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(calendarID: "calendar", id: "soon", start: 1_300, end: 1_700)

        let plan = CalendarRecordingReminderScheduler.reminderPlan(
            for: [event],
            leadMinutes: [10, 1],
            now: now,
            calendar: .current
        )

        assert(plan.immediate.map(\.identifier) == ["calendar-recording-reminder:calendar:soon:1300:10"])
        assert(plan.immediate.map { $0.fireDate } == [now])
        assert(plan.scheduled.map(\.identifier) == ["calendar-recording-reminder:calendar:soon:1300:1"])
        assert(plan.scheduled.map { Int($0.fireDate.timeIntervalSince1970) } == [1_240])
    }

    private static func testSkipsMeetingsStartedOutsideGracePeriod() {
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(id: "old", start: 600, end: 1_500)

        let plan = CalendarRecordingReminderScheduler.reminderPlan(
            for: [event],
            leadMinutes: [10],
            now: now,
            calendar: .current
        )

        assert(plan.scheduled.isEmpty)
        assert(plan.immediate.isEmpty)
    }

    private static func testExcludesAllDayTitlelessInvalidAndSelfDeclinedEvents() {
        let now = Date(timeIntervalSince1970: 1_000)
        let valid = calendarEvent(id: "valid", start: 2_000, end: 2_500)
        let allDay = calendarEvent(id: "all-day", start: 2_000, end: 2_500, isAllDay: true)
        let titleless = calendarEvent(id: "titleless", title: "  ", start: 2_000, end: 2_500)
        let invalid = calendarEvent(id: "invalid", start: 2_500, end: 2_500)
        let declined = calendarEvent(
            id: "declined",
            start: 2_000,
            end: 2_500,
            attendees: [CalendarEventAttendee(responseStatus: "declined", isSelf: true)]
        )

        let schedules = CalendarRecordingReminderScheduler.schedules(
            for: [allDay, titleless, invalid, declined, valid],
            leadMinutes: [5],
            now: now,
            calendar: .current
        )

        assert(schedules.map { $0.event.id } == ["valid"])
    }

    private static func testNotificationIdentifierIsStable() {
        let event = calendarEvent(calendarID: "calendar", id: "event", start: 2_000, end: 2_500)

        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)

        assert(identifier == "calendar-recording-reminder:calendar:event:2000:10")
    }

    private static func testNotificationIdentifierNormalizesUnsupportedLeadMinutes() {
        let event = calendarEvent(calendarID: "calendar", id: "event", start: 2_000, end: 2_500)

        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 14)

        assert(identifier == "calendar-recording-reminder:calendar:event:2000:15")
    }

    private static func testReminderGroupIdentifierIgnoresLeadMinutes() {
        let event = calendarEvent(calendarID: "calendar", id: "event", start: 2_000, end: 2_500)
        let fiveMinuteReminder = CalendarRecordingReminderSchedule(
            identifier: CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 5),
            fireDate: Date(timeIntervalSince1970: 1_700),
            event: event,
            delivery: .scheduled
        )
        let oneMinuteReminder = CalendarRecordingReminderSchedule(
            identifier: CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 1),
            fireDate: Date(timeIntervalSince1970: 1_940),
            event: event,
            delivery: .scheduled
        )

        assert(fiveMinuteReminder.reminderGroupIdentifier == oneMinuteReminder.reminderGroupIdentifier)
    }

    private static func testCalendarReminderIdentifierFilteringUsesPrefix() {
        let identifiers = CalendarRecordingReminderScheduler.calendarReminderIdentifiers(in: [
            "calendar-recording-reminder:calendar:event:2000:10",
            "obsidian-export:note",
            "calendar-recording-reminder",
        ])

        assert(identifiers == ["calendar-recording-reminder:calendar:event:2000:10"])
    }

    private static func testNotificationTitleDescribesRelativeStartTime() {
        let now = Date(timeIntervalSince1970: 1_000)
        let future = CalendarRecordingReminderSchedule(
            identifier: "future",
            fireDate: now,
            event: calendarEvent(id: "future", start: 1_600, end: 1_900),
            delivery: .scheduled
        )
        let soon = CalendarRecordingReminderSchedule(
            identifier: "soon",
            fireDate: now,
            event: calendarEvent(id: "soon", start: 1_030, end: 1_300),
            delivery: .immediate
        )
        let started = CalendarRecordingReminderSchedule(
            identifier: "started",
            fireDate: now,
            event: calendarEvent(id: "started", start: 995, end: 1_300),
            delivery: .immediate
        )

        assert(CalendarRecordingReminderScheduler.notificationTitle(for: future, now: now) == "Meeting starts in 10 minutes")
        assert(CalendarRecordingReminderScheduler.notificationTitle(for: soon, now: now) == "Meeting starts in 1 minute")
        assert(CalendarRecordingReminderScheduler.notificationTitle(for: started, now: now) == "Meeting is starting now")
    }

    private static func testNotificationCopyLocalizesWrapperAndPreservesEventTitle() throws {
        let bundle = try compiledLocalizationBundle()
        let now = Date(timeIntervalSince1970: 1_000)
        let event = calendarEvent(id: "localized", title: "Quarterly Review: Q3", start: 1_600, end: 1_900)
        let schedule = CalendarRecordingReminderSchedule(identifier: "localized", fireDate: now, event: event, delivery: .scheduled)

        assert(CalendarRecordingReminderScheduler.notificationTitle(for: schedule, now: now, language: "en", bundle: bundle) == "Meeting starts in 10 minutes")
        assert(CalendarRecordingReminderScheduler.notificationTitle(for: schedule, now: now, language: "ko", bundle: bundle) == "회의가 10분 후 시작돼요")
        assert(CalendarRecordingReminderScheduler.notificationBody(for: event, language: "ko", bundle: bundle) == "눌러서 녹음 시작: Quarterly Review: Q3")
    }

    private static func testLeadTimeOptionTitleLocalizes() throws {
        let bundle = try compiledLocalizationBundle()

        assert(
            CalendarRecordingReminderScheduler.leadTimeOptionTitle(
                10,
                language: "en",
                bundle: bundle
            ) == "10 min before"
        )
        assert(
            CalendarRecordingReminderScheduler.leadTimeOptionTitle(
                10,
                language: "ko",
                bundle: bundle
            ) == "10분 전"
        )
    }

    private static func compiledLocalizationBundle() throws -> Bundle {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let localizationRoot = ProcessInfo.processInfo.environment["QUILL_LOCALIZATION_DIR"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("build/localization")
        guard let bundle = Bundle(path: localizationRoot.path) else {
            throw NSError(domain: "CalendarRecordingReminderSchedulerTests", code: 1)
        }
        return bundle
    }

    private static func testNormalizesLeadMinutes() {
        assert(CalendarRecordingReminderScheduler.normalizedLeadMinutes(-1) == 1)
        assert(CalendarRecordingReminderScheduler.normalizedLeadMinutes(10) == 10)
        assert(CalendarRecordingReminderScheduler.normalizedLeadMinutes(500) == 120)
    }

    private static func testNormalizesLeadMinuteSelections() {
        assert(CalendarRecordingReminderScheduler.normalizedLeadMinutes([30, 10, 10, -1, 14, 500]) == [1, 10, 15, 30, 60])
        assert(CalendarRecordingReminderScheduler.normalizedLeadMinutes([]) == [CalendarRecordingReminderScheduler.defaultLeadMinutes])
    }

    private static func testNormalizesRefreshIntervalMinutesToSupportedOptions() {
        assert(CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(1) == 5)
        assert(CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(14) == 15)
        assert(CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(20) == 15)
        assert(CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(50) == 60)
    }

    @MainActor
    private static func testRescheduleReturnsSuccessfulNotificationCount() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let notificationManager = FakeNotificationManager()
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: notificationManager) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(notificationManager.addedIdentifiers == [
            CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        ])
    }

    @MainActor
    private static func testRescheduleKeepsStalePendingWhenScheduledAddFails() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let staleIdentifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 5)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [staleIdentifier])
        notificationManager.shouldFailAdd = true
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: notificationManager) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 0)
        assert(notificationManager.removedIdentifiers.isEmpty)
    }

    @MainActor
    private static func testRescheduleSendsImmediateNotificationForPendingIdentifier() async {
        let start = Date().addingTimeInterval(300).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [identifier])
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: notificationManager) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(notificationManager.addedIdentifiers == [identifier])
        assert(notificationManager.removedIdentifiers == [identifier])
    }

    @MainActor
    private static func testRescheduleRemovesStalePendingAfterScheduledAddSucceeds() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let staleIdentifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 5)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [staleIdentifier])
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: notificationManager) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(notificationManager.removedIdentifiers == [staleIdentifier])
    }

    @MainActor
    private static func testImmediateReminderUsesInAppPresenterBeforeNotification() async {
        let start = Date().addingTimeInterval(300).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [identifier])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(presenter.presentedIdentifiers == [identifier])
        assert(notificationManager.addedIdentifiers.isEmpty)
        assert(notificationManager.removedIdentifiers == [identifier])
    }

    @MainActor
    private static func testPresenterFailureFallsBackToImmediateNotification() async {
        let start = Date().addingTimeInterval(300).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [identifier])
        let presenter = FakeInAppPresenter()
        presenter.shouldPresent = false
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(presenter.presentedIdentifiers == [identifier])
        assert(notificationManager.addedIdentifiers == [identifier])
        assert(notificationManager.removedIdentifiers == [identifier])
    }

    @MainActor
    private static func testShownInAppReminderRemovesOnlyMatchingPendingNotification() async {
        let immediateStart = Date().addingTimeInterval(300).timeIntervalSince1970
        let scheduledStart = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let immediateEvent = calendarEvent(id: "meeting", start: immediateStart, end: immediateStart + 1_800)
        let scheduledEvent = calendarEvent(id: "later", start: scheduledStart, end: scheduledStart + 1_800)
        let matchingIdentifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: immediateEvent, leadMinutes: 10)
        let scheduledIdentifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: scheduledEvent, leadMinutes: 10)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [matchingIdentifier, scheduledIdentifier])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [immediateEvent, scheduledEvent] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 2)
        assert(notificationManager.removedIdentifiers == [matchingIdentifier])
    }

    @MainActor
    private static func testAcceptedButNotYetShownReminderKeepsPendingNotificationUntilShown() async {
        let start = Date().addingTimeInterval(300).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [identifier])
        let presenter = FakeInAppPresenter()
        presenter.shouldCallPresentedHandlerImmediately = false
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(notificationManager.removedIdentifiers.isEmpty)
        presenter.markPresented(identifier: identifier)
        assert(notificationManager.removedIdentifiers == [identifier])
    }

    @MainActor
    private static func testImmediateReminderUsesInAppPresenterWhenAlertsAreUnavailable() async {
        let start = Date().addingTimeInterval(300).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [identifier])
        notificationManager.canShowAlertsResult = false
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(presenter.presentedIdentifiers == [identifier])
        assert(notificationManager.addedIdentifiers.isEmpty)
        assert(notificationManager.removedIdentifiers == [identifier])
    }

    @MainActor
    private static func testScheduledReminderCreatesInAppTimerAndKeepsLocalFallback() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let identifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let notificationManager = FakeNotificationManager()
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10])

        assert(count == 1)
        assert(notificationManager.addedIdentifiers == [identifier])
        assert(notificationManager.removedIdentifiers.isEmpty)
        assert(presenter.presentedIdentifiers.isEmpty)
        assert(scheduler.pendingInAppReminderFireDates().count == 1)
    }

    @MainActor
    private static func testScheduledReminderDelaysLocalFallbackPastInAppFireDate() async {
        let start = floor(Date().timeIntervalSince1970) + 3_600
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let notificationManager = FakeNotificationManager()
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }

        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])

        guard let trigger = notificationManager.addedRequests.first?.trigger as? UNCalendarNotificationTrigger,
              let localNotificationDate = Calendar.current.date(from: trigger.dateComponents),
              let inAppFireDate = scheduler.pendingInAppReminderFireDates().first else {
            assertionFailure("Expected one scheduled local notification and one in-app timer")
            return
        }
        assert(localNotificationDate.timeIntervalSince(inAppFireDate) >= CalendarRecordingReminderScheduler.localNotificationFallbackDelay - 1)
    }

    @MainActor
    private static func testExternallyHandledReminderSuppressesSameEventInAppPresentation() async {
        let start = Date().addingTimeInterval(300).timeIntervalSince1970
        let event = calendarEvent(id: "meeting", start: start, end: start + 1_800)
        let tenMinuteIdentifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 10)
        let oneMinuteIdentifier = CalendarRecordingReminderScheduler.notificationIdentifier(for: event, leadMinutes: 1)
        let notificationManager = FakeNotificationManager(pendingIdentifiers: [tenMinuteIdentifier, oneMinuteIdentifier])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: notificationManager,
            inAppPresenter: presenter
        ) { _, _, _ in [event] }
        scheduler.markReminderHandledExternally(
            identifier: tenMinuteIdentifier,
            reminderGroupIdentifier: CalendarRecordingReminderScheduler.reminderGroupIdentifier(for: event)
        )

        let count = try! await scheduler.rescheduleNow(leadMinutes: [10, 1])

        assert(count == 0)
        assert(presenter.presentedIdentifiers.isEmpty)
        assert(notificationManager.addedIdentifiers.isEmpty)
        assert(Set(notificationManager.removedIdentifiers) == [tenMinuteIdentifier, oneMinuteIdentifier])
    }

    /// A Google account that couldn't be read keeps the reminders already
    /// scheduled for its calendars (#929). Calendar IDs may hold ":".
    @MainActor
    private static func testFailedCalendarsKeepTheirPendingReminders() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let holiday = calendarEvent(calendarID: "en.south_korea#holiday@group.v.calendar.google.com", id: "h1", start: start, end: start + 1_800)
        let kept = calendarEvent(calendarID: "team:cal", id: "k1", start: start, end: start + 1_800)
        let prefixOnly = calendarEvent(calendarID: "team", id: "p1", start: start, end: start + 1_800)
        let ids = [holiday, kept, prefixOnly].map { CalendarRecordingReminderScheduler.notificationIdentifier(for: $0, leadMinutes: 5) }
        let notificationManager = FakeNotificationManager(pendingIdentifiers: ids)
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: notificationManager) { _, _, _ in
            CalendarReminderEvents(events: [], keptCalendarIDs: ["team:cal"])
        }

        _ = try! await scheduler.rescheduleNow(leadMinutes: [5])

        assert(Set(notificationManager.removedIdentifiers) == [ids[0], ids[2]], "\(notificationManager.removedIdentifiers)")
        assert(CalendarRecordingReminderScheduler.isReminder(ids[1], inAnyOf: ["team:cal"]))
        assert(!CalendarRecordingReminderScheduler.isReminder(ids[2], inAnyOf: ["team:cal"]))
        // The other way round can't be told apart ("team" + "cal:k1…" reads
        // the same); it only keeps an extra reminder, never drops one.
    }

    /// The same meeting on two calendars: while the one whose copy was
    /// scheduled can't be read, the other copy takes over instead of a
    /// second reminder (#929 review).
    @MainActor
    private static func testKeptCopyOfAMeetingAnotherCalendarCoversIsDropped() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let work = calendarEvent(calendarID: "work:cal", id: "w1", title: "Sync", start: start, end: start + 1_800)
        let personal = calendarEvent(calendarID: "personal:cal", id: "p1", title: "Sync", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []) }
        let box = Box()
        box.value = CalendarReminderEvents(events: [work], keptCalendarIDs: [])
        let manager = FakeNotificationManager()
        manager.tracksAddedAsPending = true
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: manager, inAppPresenter: presenter) { _, _, _ in box.value }
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        box.value = CalendarReminderEvents(events: [personal], keptCalendarIDs: ["work:cal"])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        let workID = CalendarRecordingReminderScheduler.notificationIdentifier(for: work, leadMinutes: 10)
        assert(manager.removedIdentifiers.contains(workID), "the covered copy's notification goes")
        assert(scheduler.pendingInAppReminderFireDates().count == 1, "one in-app reminder for one meeting")
        // A different meeting at the same time in the kept calendar stays.
        let other = calendarEvent(calendarID: "work:cal", id: "w2", title: "Other", start: start, end: start + 1_800)
        box.value = CalendarReminderEvents(events: [other, personal], keptCalendarIDs: [])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        box.value = CalendarReminderEvents(events: [personal], keptCalendarIDs: ["work:cal"])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        let otherID = CalendarRecordingReminderScheduler.notificationIdentifier(for: other, leadMinutes: 10)
        assert(!manager.removedIdentifiers.contains(otherID), "another meeting keeps its reminder")
        withExtendedLifetime(presenter) {}
    }

    /// A reminder scheduled before Quill relaunched gives way to the same
    /// meeting on another calendar too (CodeRabbit #930).
    @MainActor
    private static func testKeptCopyFromBeforeARelaunchIsDropped() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let work = calendarEvent(calendarID: "work:cal", id: "w1", title: "Sync", start: start, end: start + 1_800)
        let personal = calendarEvent(calendarID: "personal:cal", id: "p1", title: "Sync", start: start, end: start + 1_800)
        let manager = FakeNotificationManager()
        manager.tracksAddedAsPending = true
        let before = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in
            CalendarReminderEvents(events: [work], keptCalendarIDs: [])
        }
        _ = try! await before.rescheduleNow(leadMinutes: [10])
        let after = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in
            CalendarReminderEvents(events: [personal], keptCalendarIDs: ["work:cal"])
        }
        _ = try! await after.rescheduleNow(leadMinutes: [10])
        let workID = CalendarRecordingReminderScheduler.notificationIdentifier(for: work, leadMinutes: 10)
        assert(manager.removedIdentifiers.contains(workID), "the copy from before the relaunch goes")
        withExtendedLifetime(before) {}
    }

    /// A reminder left pending because a new one couldn't be added keeps
    /// what it was for, so it still gives way to the same meeting later
    /// (CodeRabbit #930).
    @MainActor
    private static func testKeptCopyLeftByAFailedAddIsDropped() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let work = calendarEvent(calendarID: "work:cal", id: "w1", title: "Sync", start: start, end: start + 1_800)
        let other = calendarEvent(calendarID: "work:cal", id: "w2", title: "Other", start: start + 7_200, end: start + 9_000)
        let personal = calendarEvent(calendarID: "personal:cal", id: "p1", title: "Sync", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []) }
        let box = Box()
        let manager = FakeNotificationManager()
        manager.tracksAddedAsPending = true
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in box.value }
        box.value = CalendarReminderEvents(events: [work], keptCalendarIDs: [])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        manager.shouldFailAdd = true
        box.value = CalendarReminderEvents(events: [other], keptCalendarIDs: [])
        _ = try? await scheduler.rescheduleNow(leadMinutes: [10])
        manager.shouldFailAdd = false
        box.value = CalendarReminderEvents(events: [personal], keptCalendarIDs: ["work:cal"])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        let workID = CalendarRecordingReminderScheduler.notificationIdentifier(for: work, leadMinutes: 10)
        assert(manager.removedIdentifiers.contains(workID), "the copy the failed add left behind goes")
    }

    /// A kept reminder gives way to the same meeting from another calendar
    /// only once that one was shown or scheduled (CodeRabbit #930).
    @MainActor
    private static func testKeptCopyStaysWhenItsReplacementIsNotShown() async {
        let start = Date().addingTimeInterval(1_800).timeIntervalSince1970
        let work = calendarEvent(calendarID: "work:cal", id: "w1", title: "Sync", start: start, end: start + 1_800)
        let personal = calendarEvent(calendarID: "personal:cal", id: "p1", title: "Sync", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []) }
        let box = Box()
        let manager = FakeNotificationManager()
        manager.tracksAddedAsPending = true
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in box.value }
        box.value = CalendarReminderEvents(events: [work], keptCalendarIDs: [])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        let workID = CalendarRecordingReminderScheduler.notificationIdentifier(for: work, leadMinutes: 10)
        // The lead time is now past, so the personal copy is due at once.
        manager.failsImmediate = true
        box.value = CalendarReminderEvents(events: [personal], keptCalendarIDs: ["work:cal"])
        _ = try? await scheduler.rescheduleNow(leadMinutes: [40])
        assert(!manager.removedIdentifiers.contains(workID), "the work reminder stays while its replacement couldn't be shown")
        manager.failsImmediate = false
        _ = try! await scheduler.rescheduleNow(leadMinutes: [40])
        assert(manager.removedIdentifiers.contains(workID), "and goes once the replacement was shown")
    }

    /// A reminder an older build scheduled has no end saved; it still gives
    /// way to the same meeting by title and start (CodeRabbit #930).
    @MainActor
    private static func testKeptCopyFromAnOlderBuildIsDropped() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let work = calendarEvent(calendarID: "work:cal", id: "w1", title: "Sync", start: start, end: start + 1_800)
        let personal = calendarEvent(calendarID: "personal:cal", id: "p1", title: " sync ", start: start, end: start + 1_800)
        let other = calendarEvent(calendarID: "personal:cal", id: "p2", title: "Other", start: start, end: start + 1_800)
        let manager = FakeNotificationManager()
        manager.tracksAddedAsPending = true
        manager.dropsEventEnd = true
        let before = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in
            CalendarReminderEvents(events: [work], keptCalendarIDs: [])
        }
        _ = try! await before.rescheduleNow(leadMinutes: [10])
        let workID = CalendarRecordingReminderScheduler.notificationIdentifier(for: work, leadMinutes: 10)
        let unrelated = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in
            CalendarReminderEvents(events: [other], keptCalendarIDs: ["work:cal"])
        }
        _ = try! await unrelated.rescheduleNow(leadMinutes: [10])
        assert(!manager.removedIdentifiers.contains(workID), "another meeting at that time leaves it")
        let after = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, _ in
            CalendarReminderEvents(events: [personal], keptCalendarIDs: ["work:cal"])
        }
        _ = try! await after.rescheduleNow(leadMinutes: [10])
        assert(manager.removedIdentifiers.contains(workID), "the older build's copy goes")
        withExtendedLifetime(before) {}
        withExtendedLifetime(unrelated) {}
    }

    /// A reminder already shown isn't shown again after its calendar was
    /// kept for a refresh and then read again (#929 review).
    @MainActor
    private static func testShownReminderStaysShownWhileItsCalendarIsKept() async {
        // Started a minute ago: inside the grace period, so it shows now.
        let start = Date().addingTimeInterval(-60).timeIntervalSince1970
        let event = calendarEvent(calendarID: "team:cal", id: "s1", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []) }
        let box = Box()
        box.value = CalendarReminderEvents(events: [event], keptCalendarIDs: [])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: FakeNotificationManager(), inAppPresenter: presenter) { _, _, _ in box.value }
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        let shown = presenter.presentedIdentifiers.count
        assert(shown >= 1)
        box.value = CalendarReminderEvents(events: [], keptCalendarIDs: ["team:cal"])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        box.value = CalendarReminderEvents(events: [event], keptCalendarIDs: [])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        assert(presenter.presentedIdentifiers.count == shown, "shown once, got \(presenter.presentedIdentifiers)")
    }

    /// A kept reminder whose timer came due while a refresh was running
    /// still shows once the refresh keeps it (#929 review).
    @MainActor
    private static func testKeptReminderMissedDuringARefreshStillShows() async {
        let start = Date().addingTimeInterval(600 + 1).timeIntervalSince1970
        let event = calendarEvent(calendarID: "team:cal", id: "m1", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []); var delay: UInt64 = 0 }
        let box = Box()
        box.value = CalendarReminderEvents(events: [event], keptCalendarIDs: [])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: FakeNotificationManager(), inAppPresenter: presenter) { _, _, _ in
            if box.delay > 0 { try await Task.sleep(nanoseconds: box.delay) }
            return box.value
        }
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 60)
        try? await Task.sleep(nanoseconds: 300_000_000)
        // The next refresh reads slowly; the timer comes due meanwhile.
        box.value = CalendarReminderEvents(events: [], keptCalendarIDs: ["team:cal"])
        box.delay = 1_500_000_000
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 60)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        assert(presenter.presentedIdentifiers.contains { $0.contains(":team:cal:m1:") }, "the missed reminder shows")
        scheduler.stop()
    }

    /// A kept reminder still shows in the app after another source asks
    /// for a new schedule, which starts a new generation (#929 review).
    @MainActor
    private static func testKeptReminderFiresAfterANewSchedule() async {
        // Fires 1.5 s from now with a 10-minute lead.
        let start = Date().addingTimeInterval(600 + 1.5).timeIntervalSince1970
        let event = calendarEvent(calendarID: "team:cal", id: "k2", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []) }
        let box = Box()
        box.value = CalendarReminderEvents(events: [event], keptCalendarIDs: [])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: FakeNotificationManager(),
            inAppPresenter: presenter
        ) { _, _, _ in box.value }

        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 60)
        try? await Task.sleep(nanoseconds: 300_000_000)
        assert(scheduler.pendingInAppReminderFireDates().count == 1)
        // The account fails; another source changes and asks again.
        box.value = CalendarReminderEvents(events: [], keptCalendarIDs: ["team:cal"])
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 60)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        assert(presenter.presentedIdentifiers.contains { $0.contains(":team:cal:k2:") }, "the kept reminder shows in the app")
        scheduler.stop()
    }

    @MainActor
    private static func testKeptReminderStillGetsInAppTimer() async {
        let start = Date().addingTimeInterval(3_600).timeIntervalSince1970
        let event = calendarEvent(calendarID: "team:cal", id: "k1", start: start, end: start + 1_800)
        final class Box { var value = CalendarReminderEvents(events: [], keptCalendarIDs: []) }
        let box = Box()
        box.value = CalendarReminderEvents(events: [event], keptCalendarIDs: [])
        let presenter = FakeInAppPresenter()
        let scheduler = CalendarRecordingReminderScheduler(
            notificationManager: FakeNotificationManager(),
            inAppPresenter: presenter
        ) { _, _, _ in box.value }

        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        assert(scheduler.pendingInAppReminderFireDates().count == 1)
        box.value = CalendarReminderEvents(events: [], keptCalendarIDs: ["team:cal"])
        _ = try! await scheduler.rescheduleNow(leadMinutes: [10])
        assert(scheduler.pendingInAppReminderFireDates().count == 1, "the kept reminder still shows in the app")
        withExtendedLifetime(presenter) {}
    }

    private static func calendarEvent(
        calendarID: String = "calendar",
        id: String,
        title: String = "Meeting",
        start: TimeInterval,
        end: TimeInterval,
        isAllDay: Bool = false,
        attendees: [CalendarEventAttendee] = []
    ) -> CalendarEvent {
        CalendarEvent(
            id: id,
            calendarID: calendarID,
            title: title,
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end),
            isAllDay: isAllDay,
            attendees: attendees
        )
    }

    private enum TestNotificationError: Error {
        case addFailed
    }

    @MainActor
    private final class FakeInAppPresenter: CalendarRecordingReminderInAppPresenting {
        var shouldPresent = true
        var shouldCallPresentedHandlerImmediately = true
        var presentedIdentifiers: [String] = []
        private var pendingPresentedHandlers: [String: (CalendarRecordingReminderSchedule) -> Void] = [:]
        private var schedulesByIdentifier: [String: CalendarRecordingReminderSchedule] = [:]

        func presentCalendarRecordingReminder(
            _ schedule: CalendarRecordingReminderSchedule,
            onPresented: @escaping (CalendarRecordingReminderSchedule) -> Void
        ) async -> Bool {
            presentedIdentifiers.append(schedule.identifier)
            guard shouldPresent else { return false }
            if shouldCallPresentedHandlerImmediately {
                onPresented(schedule)
            } else {
                pendingPresentedHandlers[schedule.identifier] = onPresented
                schedulesByIdentifier[schedule.identifier] = schedule
            }
            return true
        }

        func markPresented(identifier: String) {
            guard let schedule = schedulesByIdentifier[identifier] else { return }
            pendingPresentedHandlers[identifier]?(schedule)
        }
    }

    /// An Apple-only change may reuse cached Google events, but never in
    /// place of a fresh refresh that hasn't finished.
    @MainActor
    private static func testRefreshTellsTheProviderWhetherCachedEventsMayBeReused() async {
        let manager = FakeNotificationManager()
        var seen: [Bool] = []
        var gate: CheckedContinuation<Void, Never>?
        var blocksNext = true
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: manager) { _, _, reusesCachedEvents in
            seen.append(reusesCachedEvents)
            if blocksNext {
                blocksNext = false
                await withCheckedContinuation { gate = $0 }
            }
            return []
        }
        func settle(until count: Int) async {
            for _ in 0..<200 where seen.count < count { await Task.yield() }
        }
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 15)
        await settle(until: 1)
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 15, reusesCachedEvents: true)
        gate?.resume()
        await settle(until: 2)
        precondition(seen == [false, false], "a fresh refresh in flight isn't replaced by a reuse")
        for _ in 0..<50 { await Task.yield() }
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 15, reusesCachedEvents: true)
        await settle(until: 3)
        precondition(seen == [false, false, true])
        scheduler.stop()
    }

    /// A refresh that only reuses cached events fetched nothing new, so the
    /// next fresh fetch stays on schedule (#491).
    @MainActor
    private static func testReuseKeepsTheRefreshTimerRunning() async {
        let scheduler = CalendarRecordingReminderScheduler(notificationManager: FakeNotificationManager()) { _, _, _ in [] }
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 15)
        let firstFireDate = scheduler.refreshTimerFireDate()
        precondition(firstFireDate != nil)
        try? await Task.sleep(nanoseconds: 20_000_000)
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 15, reusesCachedEvents: true)
        precondition(scheduler.refreshTimerFireDate() == firstFireDate, "a reuse keeps the timer")
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 30, reusesCachedEvents: true)
        precondition(scheduler.refreshTimerFireDate() != firstFireDate, "a new interval restarts it")
        let secondFireDate = scheduler.refreshTimerFireDate()
        try? await Task.sleep(nanoseconds: 20_000_000)
        scheduler.start(leadMinutes: [10], refreshIntervalMinutes: 30)
        precondition(scheduler.refreshTimerFireDate()! > secondFireDate!, "a fresh refresh restarts it")
        scheduler.stop()
    }

    @MainActor
    private final class FakeNotificationManager: CalendarRecordingReminderNotificationManaging {
        var shouldFailAdd = false
        var canShowAlertsResult = true
        var addedIdentifiers: [String] = []
        var addedRequests: [UNNotificationRequest] = []
        var removedIdentifiers: [String] = []
        private let pendingIdentifiers: [String]
        /// Scheduled requests stay pending until removed, like the system's.
        var tracksAddedAsPending = false

        init(pendingIdentifiers: [String] = []) {
            self.pendingIdentifiers = pendingIdentifiers
        }

        func canShowAlerts() async -> Bool {
            canShowAlertsResult
        }

        func add(_ request: UNNotificationRequest) async throws {
            if shouldFailAdd {
                throw TestNotificationError.addFailed
            }
            addedIdentifiers.append(request.identifier)
            addedRequests.append(request)
        }

        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
            removedIdentifiers.append(contentsOf: identifiers)
        }

        func pendingNotificationRequestIdentifiers() async -> [String] {
            guard tracksAddedAsPending else { return pendingIdentifiers }
            let removed = Set(removedIdentifiers)
            return (pendingIdentifiers + addedRequests.filter { $0.trigger != nil }.map(\.identifier))
                .filter { !removed.contains($0) }
        }

        /// Payloads as an older build saved them, without the end.
        var dropsEventEnd = false

        func pendingNotificationRequestUserInfo() async -> [String: [AnyHashable: Any]] {
            let removed = Set(removedIdentifiers)
            var payloads: [String: [AnyHashable: Any]] = [:]
            for request in addedRequests where request.trigger != nil && !removed.contains(request.identifier) {
                var userInfo = request.content.userInfo
                if dropsEventEnd {
                    userInfo["eventEnd"] = nil
                    userInfo["eventIsAllDay"] = nil
                }
                payloads[request.identifier] = userInfo
            }
            return payloads
        }

        func deliveredNotificationRequestIdentifiers() async -> [String] {
            []
        }

        var failsImmediate = false

        func sendImmediateNotification(_ request: UNNotificationRequest) async -> Bool {
            if failsImmediate { return false }
            addedIdentifiers.append(request.identifier)
            addedRequests.append(request)
            return true
        }
    }
}
