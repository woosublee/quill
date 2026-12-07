# Several Google accounts for calendars — Design

**Date:** 2026-12-07
**Issue:** woosublee/quill#929
**Status:** Screen settled with the owner; design awaiting review
**Mockup:** https://claude.ai/artifact/DsqxjrzaPPwjAjJGekhKaD ("확정안")

## Intent

The owner keeps meetings in more than one personal Google account and wants
all of them in Quill: meeting recording reminders, calendar-based note titles,
and attendees should come from every account. A company Google Workspace
account may join later. Today the Mac connects exactly one Google account.

Success: connect a second (third…) Google account from Settings › Calendar,
pick its calendars, and its meetings remind, title, and fill notes exactly
like the first account's, while every account can be reconnected or
disconnected on its own.

## Goals

- Any number of Google accounts, each with its own sign-in, calendar
  selection, status, and controls.
- Everything that reads Google events today reads every connected account:
  reminders, note calendar matching (on save, launch, calendar change, opening
  a note), the import sheet's calendar lookup, and anything that uses the
  event list derived from them.
- A problem with one account (reconnect needed, refresh failed, admin
  refusal) affects only that account's row and events.
- An existing connection keeps working after the update with no new sign-in
  and the same selection.

## Non-goals

- iPhone. It reads calendars only through EventKit, so several Google
  accounts added in iOS Settings already show there.
- More than one Apple Calendar row. EventKit already covers every account
  added to macOS (the owner's work calendar arrives that way today).
- Special handling for Workspace admins who block third-party apps. Google's
  sign-in page refuses them and no account is added.
- Reordering accounts by hand.

## Anti-goals

- A second code path for "extra" accounts next to the original one (option B
  in the discussion). Every account goes through the same code.
- A new look. Rows reuse today's Google row, buttons, status labels, and
  health messages.
- One account's failure blanking reminders or titles that other accounts
  could still provide.

## Approaches considered

- **A. Turn the one connection into a list of accounts (chosen).** Each
  account owns a token, selection, health, and cached events. Existing code
  that reads "the" Google connection reads all accounts instead.
- **B. Keep the original connection and add "extra accounts" beside it.**
  Faster to start, but two paths do the same work and every later fix has to
  be made twice. Rejected.
- **C. Tell people to add accounts in macOS and use Apple Calendar.** Works
  today without code, but the owner wants the Google accounts connected in
  Quill directly. Rejected.

Screen layouts considered: rows under a "Google Calendar" group header,
the Calendar-app-style checklist, and an Internet-Accounts-style list with
detail. The owner chose one row per account, each with the Google logo, Google
accounts first and Apple last.

## Current state (Mac, `c61e3a6`)

- `GoogleCalendarTokenStore`: one Keychain item (service
  `<bundle id>.google-calendar`, account `oauth-token`) holding
  `GoogleCalendarOAuthToken` (access, refresh, expiry, optional email).
- `GoogleCalendarConnectionState` (`CalendarIntegrationModels.swift`):
  `isConnected`, `accountEmail`, `selectedCalendarIDs`, `lastErrorMessage`,
  `health` (`GoogleCalendarHealth`: status, checkedAt, message,
  affectedFeature). One instance: `AppState.googleCalendarConnection`.
- Persisted in UserDefaults: `google_calendar_selected_ids` (string set) and
  `google_calendar_connection_metadata` (`GoogleCalendarConnectionMetadata`,
  the email).
- The account email comes from the token when present, else from the primary
  calendar's ID (`GoogleCalendarAccount.label`). Token exchange returns no
  email, so in practice the primary calendar ID is the account's address.
- `connectGoogleCalendar()` runs PKCE OAuth with a loopback receiver, saves
  the token, clears the selection, loads calendars, and opens the selection
  sheet. `hasPendingGoogleCalendarOAuthConnection`, `isGoogleCalendarBusy`,
  and `googleCalendarConnectionGeneration` are single values.
- Readers of Google events: `fetchGoogleCalendarReminderEvents` (reminders,
  with `googleReminderEventsCache` and offline stand-in),
  `googleCalendarEventFetch` / `googleCalendarEventsForMatch` (note matching),
  and the import sheet (`AudioImportCalendarSection` observes
  `$googleCalendarConnection`). `CalendarEventCollection.combine`
  (`AppleCalendarModels.swift`) merges the Google result with Apple's
  through `CalendarEventMerger` (Google group first, so its attendee data
  wins). It tolerates a Google failure when Apple is present only if the
  caller asks; reminders don't (`toleratesGoogleFailure: false`), so today a
  Google failure stops new reminders but leaves scheduled ones alone.
- Note matching on launch, calendar change, and note open acts only when
  `readCalendarEventsForMatching` reports `isComplete`, which needs the Google
  selection read in full.
- The email is never actually stored: token exchange sets
  `accountEmail: nil` and `loadGoogleCalendars` keeps `token.accountEmail ??
  existing`, so `google_calendar_connection_metadata` holds a nil email for
  every existing user. The settings label falls back to the primary calendar
  ID on screen only. Google `calendarMatch.accountID` is therefore `nil` in
  every note today.
- "Connected" at launch comes from the metadata in UserDefaults, not from the
  Keychain item; an unreadable Keychain shows "Reconnect required".
- Also single-valued today: the network-return recheck
  (`GoogleCalendarNetworkRecheck`, `googleRemindersAwaitNetwork`), the launch
  health check (`startGoogleCalendarHealthCheck`, called from `AppDelegate`),
  `loadGoogleCalendarsIfNeeded`, `calendarDayEvents`,
  `GoogleReminderEventsCache`, and the reminder card's "Connect a calendar
  first." and reminder health lines.
- `CalendarReminderAvailability.isAvailable(googleConnected:googleSelected:…)`
  gates reminders and matching.
- Settings: `googleCalendarRow` in `SettingsView.swift` and
  `CalendarSelectionSheet(provider: .google)`, which reads
  `availableGoogleCalendars` and `googleCalendarConnection.selectedCalendarIDs`.

## Design

### 1. Account model

- New `GoogleCalendarAccountState` (Codable, Equatable), one per account:
  - `id`: the account key, the account address lowercased. It comes from the
    primary calendar's ID, the same source used for the label today.
  - `email`: the address as Google returns it, for display.
  - `selectedCalendarIDs`, `lastErrorMessage`, and `health`. These are the
    fields of today's `GoogleCalendarConnectionState`.
- Kept in memory only per account: `availableCalendars`, the reminder events
  cache, `isBusy`, and a connection generation.
- `AppState.googleCalendarAccounts: [GoogleCalendarAccountState]`, in the
  order accounts were connected. A separate `pendingGoogleSignIn` describes
  the row being signed in (see §4).
- `googleCalendarConnection` and the single-value flags are removed. Every
  place that read them reads the account list or a specific account.

### 2. Storage and migration

- Keychain: one item per account, same service, account
  `oauth-token.<account key>`. `GoogleCalendarTokenStore` gains
  `load/save/delete(accountKey:)`. Every Keychain item keeps today's
  accessibility class and authentication-UI options.
- UserDefaults: `google_calendar_accounts`, a JSON array of
  `{id, email, selectedCalendarIDs}` in display order. Health stays in memory,
  as today.
- Migration runs on launch when `google_calendar_connection_metadata` exists
  (today's "connected" signal) and `google_calendar_accounts` doesn't.
  Because no email was ever stored, every existing connection migrates the
  same way:
  1. Write the accounts array with one account under the temporary key
     `legacy`, carrying the legacy selection. Its token stays in the legacy
     Keychain item for now, and the old defaults keys are removed after the
     array is written. A crash before the array is written leaves the old
     keys, so migration runs again.
  2. The first successful calendar-list load of the `legacy` account reveals
     the primary calendar ID. The token is then written under
     `oauth-token.<key>`, the account is re-keyed in the array, and the legacy
     Keychain item is deleted, in that order.
  3. If the Keychain can't be read, the `legacy` account shows "Reconnect
     required", as today.
  - Reconnecting a `legacy` account takes over that row only when the
    sign-in is the same account: its address matches the saved one, or,
    with no address saved, a selected calendar is in its list or nothing
    was selected. Any other account is added as a new row. *(Changed in
    review.)*
  - If another account already has the key the `legacy` account turns out to
    have, the two merge: the existing account keeps its place, and the
    selections are combined. It keeps its own token only when that one is
    known to work; otherwise the legacy token, which just read the
    calendars, is saved.
- Rollback to an older build: that build looks for `oauth-token` and finds
  nothing, so it shows Not connected. Accepted; release notes don't need to
  mention it.

### 3. Fetching events from several accounts

- One helper, `googleEvents(from:to:reportsHealth:)`, fetches the selected
  calendars of each account, with each account's own valid token. It returns
  a result per account:
  `[(accountKey, Result<[CalendarEvent], Error>, hadPartialFailure)]`.
- What notes store doesn't change: Google `calendarMatch.accountID` stays
  `nil`, as it is in every note today, and `CalendarEvent` in
  `QuillNoteCore` gets no new field. Synced bytes and the shared package are
  untouched. Which account an event came from is known only on the Mac,
  during the fetch (for health and caching). *(My call: storing the email
  would put a new identifier into iCloud and change shared API for no
  visible gain.)*
- `CalendarEventCollection.combine` takes the list of per-account Google
  results:
  - Successful accounts form groups, in account order, ahead of Apple.
  - A failed account is left out; the call throws only when every source
    failed.
  - `CalendarEventMerger` then deduplicates. When a meeting is in two
    accounts, the earlier account in the list wins.
- **Reminders when an account fails.** Its saved events (reuse cache or
  offline stand-in) are used when it has them. When it has none, the other
  accounts' reminders are updated, and the reminders already scheduled for
  the failed account's calendars are kept as they are (the reminder
  identifier carries the calendar ID). This is today's "a failure leaves
  scheduled reminders alone", applied per account. *(My call.)*
- **Note matching when an account fails.** An account that needs reconnect
  is left out of the completeness check, as if nothing were selected in it,
  because only the person can bring it back. An account with a temporary
  failure (offline, server error) still makes the read incomplete, so the
  lookup waits and tries again, as today. *(My call.)*
- Reminder fetches keep a reuse cache and an offline stand-in per account,
  so one account refreshing doesn't throw away another's saved events.
- Health is recorded on the account that failed (`recordGoogleCalendarFailure`,
  `markGoogleCalendarNeedsReconnect`, etc. take an account key).
- `CalendarReminderAvailability.isAvailable` becomes "any Google account with
  a selection, or Apple with a selection".

### 4. Connecting, reconnecting, disconnecting

- **Add Google Account… or Connect.** Both run the same OAuth flow. A
  pending row appears at the end of the Google rows with the copy "Finish
  signing in to Google in your browser" and Cancel. Only one sign-in runs at a
  time; Add Google Account… is disabled while one is pending.
- **Google shows its account chooser.** The authorization request asks for
  `prompt=select_account consent` instead of `consent` alone, so a browser
  already signed in to one Google account still lets the person pick
  another. Without it, Add Google Account… would often reuse the signed-in
  account and end at "already connected". This changes the provider request
  and is called out in the PR. *(My call.)*
- **After the code exchange,** load the calendar list with the new token to
  learn the primary calendar ID, which becomes the account key:
  - **New key:** append the account with an empty selection, save the token,
    and open the selection sheet for that account. This matches today's
    first connection.
  - **Existing key:** replace that account's token and keep its selection.
    Clear its health and show the one-time note "<email> is already
    connected. Quill refreshed its sign-in." on its row. No new row.
  - **Calendar-list load fails:** discard the new token, remove the pending
    row, and show the error where the pending row was, as the connect error
    shows today.
- **Reconnect** (⋯ on a row) runs the same flow. The result must be the same
  account key; a different account is added as a new account instead of
  replacing this one. A `legacy` account follows the same rule (§2).
- **Disconnect** (⋯ on a row) deletes that account's token, selection, cache,
  and calendars. It reschedules reminders and leaves other accounts alone.
  Disconnecting the last account returns the screen to today's
  "Google Calendar · Not connected · Connect".
- **Sync Now** (↻ on a row) reloads that account's calendars and events.

### 5. Settings screen

Order inside the "Calendar Connections" card: Google account rows, then
**Add Google Account…**, then the Apple Calendar row, then "Refresh calendars".

- **No accounts and no pending sign-in:** today's `googleCalendarRow` exactly.
  That is the Google logo, "Google Calendar", "Not connected", and Connect.
- **Account row:** today's connected row with one change. The title is the
  account email instead of "Google Calendar", followed by the selected
  calendar names in small text, and the status line drops the email:
  "Connected · last checked 8:52 PM".
- **Buttons on an account row:** ↻, Choose Calendars…, and ⋯ with Reconnect
  and Disconnect. Choose Calendars… is `.borderedProminent` when the account
  has no selection, the rule the Apple row already uses.
- **Problems on an account row:** the health and error messages show under
  that row only.
- **Add Google Account… row:** a "+" and the label, indented to the row text,
  shown when at least one account exists.
- **Selection sheet:** `CalendarSelectionSheet` takes the account key. Its
  title stays "Choose Google Calendars", with the account email under it.
- **New strings,** with English and Korean in the String Catalog:
  - "Add Google Account…" (ko: "Google 계정 추가…")
  - "Finish signing in to Google in your browser" (ko: "브라우저에서 Google
    로그인을 마쳐 주세요")
  - "%@ is already connected. Quill refreshed its sign-in." (ko: "%@는 이미
    연결돼 있어요. 로그인 정보를 새로 고쳤어요.")
  - The pending row's title, "New account" (ko: "새 계정").
- **Meeting Recording Reminders card:** "Connect a calendar first." shows
  when no account and no Apple calendar has a selection. Its reminder health
  line keeps today's copy and shows when any Google account needs attention;
  the account rows above say which one. *(My call: no per-account copy in
  that card.)*

### 6. Other readers

Each of these reads every account instead of the one connection:

- `AudioImportCalendarSection` observes the account list instead of
  `$googleCalendarConnection`.
- `calendarDayEvents` and `readCalendarEventsForMatching` (completeness, §3).
- The network-return recheck: `GoogleCalendarNetworkRecheck` and
  `googleRemindersAwaitNetwork` become per account, and a recheck runs for
  each account that was offline.
- The launch health check and `loadGoogleCalendarsIfNeeded`: run for each
  account.
- `setGoogleCalendarSelected` / `setGoogleCalendarSelection` take an account
  key and save the accounts array.
- `GoogleReminderEventsCache` is kept per account key.
- The `accountID` passed for imported notes and for matches on save, on
  recent-note lookup, and on note open stays `nil` for Google (§3).
- Run Log and Debug lines that print the connection keep their current
  privacy rules: no emails in logs.

## Testing

- Unit tests (synthetic accounts, mocked Keychain and transport):
  - **Migration:** legacy metadata and selection become one `legacy` account
    with the same selection; the first calendar-list load re-keys it and moves
    the token; a crash before the array is written runs migration again; an
    unreadable Keychain shows Reconnect required; a `legacy` account whose key
    matches an existing account merges into it.
  - **Connect:** a new key appends an account; the same key replaces the
    token, keeps the selection, and shows the note; a failed list load leaves
    no account behind.
  - **Fetch:** one account failing still returns the other accounts' and
    Apple's events. Every source failing throws. A duplicate meeting keeps
    the first account's copy. Google matches still store `accountID == nil`.
  - **Reminders:** a failed account with no saved events keeps its scheduled
    reminders while another account's are updated.
  - **Matching:** a needs-reconnect account doesn't block completeness; an
    offline account does.
  - **Sign-in request:** the authorization URL carries
    `prompt=select_account consent`.
  - **Availability:** true when any account has a selection.
  - **Disconnect:** removes only that account's token, defaults entry, and
    cache.
  - **Presentation:** row titles, status line without the email, the
    prominent button with no selection, and the zero-account row matching
    today's.
- Manual checks on Quill Dev, two personal Google accounts:
  1. After updating from a build with one account connected, the account
     still shows Connected with the same calendars, and no sign-in appears.
  2. Add Google Account… opens the browser and the pending row shows. After
     sign-in, the selection sheet opens for the new account.
  3. A meeting in the second account triggers a reminder, and a recording
     during it takes its title and attendees.
  4. Adding the first account again shows the "already connected" note and
     no second row.
  5. Disconnecting one account leaves the other's reminders working.
     Disconnecting both shows today's "Not connected" row.

## Left to the builder

- How the per-account fetches are scheduled: sequential or concurrent with a
  small limit.
- The exact Swift names, and whether the account list lives in AppState or a
  small store it owns.
- Whether `CalendarEventCollection.combine`'s new signature takes an array or a
  small result type.
