# Quill maintenance guide

Quill is a native macOS menu-bar dictation and meeting-notes app built directly
with `swiftc` and Make. It does not use an Xcode project for the application
build. Preserve that architecture unless a separately approved migration says
otherwise.

## Repository map

- `Sources/App.swift` and `Sources/AppDelegate.swift`: app lifecycle.
- `Sources/AppState.swift`: central pipeline orchestration and shared state.
- `Sources/AudioRecorder.swift` and `Sources/SystemAudioRecorder.swift`: audio capture.
- `Sources/TranscriptionService.swift`, `Sources/RealtimeTranscriptionService.swift`,
  and the native Whisper sources: transcription backends.
- `Sources/PostProcessingService.swift`: transcript cleanup and command transforms.
- `Sources/AppContextService.swift`: foreground-app metadata and screenshots.
- `Sources/ShortcutCore/`: shortcut models, matching, and session behavior.
- `Sources/PipelineHistoryStore.swift` and `Sources/NoteAssetStore.swift`: local note history.
- `Sources/UpdateManager.swift`: Sparkle update behavior.
- `Sources/SettingsView.swift`, `Sources/SetupView.swift`, and other SwiftUI files: UI.
- Setup (#1029): `Sources/SetupFlow.swift` holds the rules (which steps show,
  what each needs, where a relaunch resumes);
  `Sources/SetupController.swift` keeps the state and does the work through
  `SetupSystem`, which `Tests/SetupControllerTests.swift` replaces with an
  invented one; `Sources/SetupView.swift` draws the frame,
  `Sources/SetupStepViews.swift` and `Sources/SetupComponents.swift` each
  step's content, and `Sources/SetupScenes.swift` and
  `Sources/SetupSyncDevices.swift` the moving pictures, the iPhone app's.
  `Sources/SyncTurnOn.swift` is how a place is chosen and sync turned on, for
  setup and Settings › Sync alike.
- `Sources/SpeakerLabel*.swift`, `Sources/SpeakerTranscriptView.swift`, and
  `Helpers/QuillSpeakers/`: speaker labels (#190). The helper is its own Swift
  package because FluidAudio needs macOS 14 (Apple silicon only); the app runs
  it like `whisper-cli`, and shows no speaker button where it can't run. The
  helper only reads its arguments and writes the result: the work is
  `Packages/QuillSpeakerPipeline` (below), which the iPhone runs in its app.
  Both models (about 801 MB) are pinned by commit and SHA-256 in
  `QuillNoteCore`'s `SpeakerLabelModel` and downloaded only when the person
  asks. Labels
  are never part of the note: they are one file per note in
  `SpeakerLabels/Notes/`, sync as the note's `speakers` field, go to an MCP
  client in `get_note` (#973, only when the person turned MCP on), and are
  deleted with the note
  (files of notes that are gone are swept only while no archived history could
  bring them back). Turns on screen save what was typed when
  `SpeakerLabelController.saveTyping` is posted, before labels are replaced. A
  summary reads the transcript with names, but its saved quotes and
  fingerprint are the plain transcript's, so other devices don't see it as
  stale. `make SPEAKER_LABELS=0` with a new `BUILD_DIR` leaves the helper out.
- `Sources/DesignSceneFixture.swift`: development-only screenshots of the note
  window (#697), to compare with the iPhone's. It runs only in an app built
  with the `com.woosublee.quill.shots` bundle identifier and launched with
  `-QuillDesignScene <name>` (a `DesignSceneFixture.Scene` case), on invented
  notes in a temporary folder; sync, calendar, updates, shortcuts, and the
  Keychain stay off. Build it with
  `make ARCH="$(uname -m)" BUILD_DIR="$HOME/Library/Caches/quill-shots-build" APP_NAME="Quill Shots" BUNDLE_ID=com.woosublee.quill.shots`,
  then run `open -n "$HOME/Library/Caches/quill-shots-build/Quill Shots.app" --args -QuillDesignScene noSelection -AppleLanguages '(ko)'`.
  Add `-QuillDesignSnapshot <path prefix>` to draw the windows into PNG files
  and quit, when the screen is locked (glass doesn't draw this way).
  The `setup` scene draws one step of setup: add `-QuillDesignSetupStep
  <name>` (a `DesignSceneFixture.SetupPicture` case) and
  `-QuillDesignAppearance dark` for the dark look, `-QuillDesignMinimumSize`
  for the smallest window; it asks for no permission.
  Quit the open scene (`pkill -x "Quill Shots"`) before launching the next:
  every scene uses the same temporary folder and empties it at launch and quit.
- `Sources/ModelPopoverView.swift`: the panel under the Note Browser's model
  button: transcription, cleanup, summaries, and speakers, each with its
  switch and models, on the settings Settings › Models edits. Its tabs and
  words are `QuillProviderCore`'s `ModelFeatureTab`, which the iPhone's model
  sheet uses too; picking and downloading are in `AppState` (Model popover).
- `Sources/DevelopmentModelSharing.swift`: Quill Dev uses the models the
  released Quill downloaded on the same Mac (#972). At launch it hard-links
  each Native Whisper model, whole Local AI model, and whole speaker model
  Quill has and it has nothing of; Quill's files are never written, because
  every installer renames a temporary file into place. The links made are
  recorded in `SharedModelLinks.json`, so Settings › Debug can turn it off to
  test a first download (they are removed at the next launch) even after
  Quill replaced its own copy. The released app never runs it
  (`DevelopmentModelSharing+Live.swift`).
- `Packages/QuillNoteSyncCore/`: note sync record, merge, payload, CloudKit,
  and audio-part logic shared with the iPhone app (#634), and how the sync
  status reads (`NoteSyncStatusPresentation`): which problem shows first
  (`NoteSyncProblem`: full iCloud storage, then an account to look at, then
  offline), the whole line's order after them (`NoteSyncLine`: notes that
  couldn't sync, recordings waiting for Wi-Fi, notes going up and down (`NoteSyncTraffic`, #1032), a failed fetch,
  up to date; offline isn't a warning), its copy keys, and the "x min. ago"
  text in the locale the app passes, and the notices above a saved meeting
  summary (`NoteSummaryNotice`, #697): which show and in what order, each
  one's image, tint, copy keys, and button ("View Models" when the setting is
  off or the model is missing), and the dismissal it syncs (next to
  `NoteNoticeDismissals`). Each app translates the keys with its own String
  Catalog, and keeps what a notice's button does. It also decides which
  recording Optimize Storage may remove from a device's own storage
  (`NoteAudioOffloadPolicy`: seven days unused on that device, a transcribed
  note whose parts iCloud holds, sync on), when iCloud confirms it
  (`isConfirmedInICloud`: every part there and iCloud's note naming the same
  marker), and
  holds the switch's copy keys (`NoteAudioOffloadCopy`), and how a pass
  goes on both apps (`NoteAudioOffloadPass`: at most 20 notes asked per pass,
  the longest unused first, a note iCloud didn't confirm left out for a day,
  only a plain non-empty file the marker's size, and a development build's
  shorter period). The setting, the last-used date, when the pass runs,
  asking iCloud, and removing the file stay in `Sources/`.
  It also holds what Turn Off and Delete from iCloud says when recordings
  are only in iCloud (`NoteAudioICloudOnlySummary`,
  `NoteAudioICloudDeleteCopy`) and whether there is room to download them
  first (`NoteAudioICloudDeletePolicy`); the list, the downloads, the disk
  query, and the delete stay in `Sources/`. It also decides what must be on
  a device before everything is deleted from iCloud
  (`NoteAudioICloudDeleteCheck`, #839); the reads and the merge stay in
  `Sources/`. It also decides whether a note's recording can be had right
  now (`NoteAudioAvailability`, #836): here, downloading, downloadable, or
  why not, decided in this order: a running download, sync off (a lost
  file with no marker is no audio), no marker yet, waiting for Wi-Fi, then
  the last failure for the same marker. Each app reads the inputs and runs
  the download itself.
  It also holds what both CloudKit engines ask iCloud apart from
  `CKSyncEngine` (`NoteSyncCloudReads`: which audio parts and notes it
  holds, whether the notes zone is there, why a zone wasn't deleted, and
  the hash that tells accounts apart); each engine, its delete, and its
  uploads stay in the app.
  It also holds Google Drive sync's shared parts (#1010): the requests and
  their replies (`NoteSyncDriveAPI`, `NoteSyncDriveLayout`), sending them
  with a token refreshed once when Drive refuses it (`DriveClient`), Google
  OAuth with PKCE (`GoogleOAuth`, whose token the Mac's calendar keeps too),
  the Drive account and its Keychain item (`GoogleDriveAccount`,
  `GoogleDriveTokenStore`), the token refresh (`GoogleDriveTokens`), and
  the Drive engine itself (`NoteSyncDriveEngine`: the folder's format
  file, the changes feed, second copies, sends, recordings, and Turn Off
  and Delete), with what an engine reports and answers
  (`NoteSyncEngineResults.swift`). Each app gives the engine a sink for
  its coordinator and its wakeups (`NoteSyncDriveEngine+Mac.swift` on the
  Mac), and runs Google's page and its own redirect; the Mac's loopback
  sign-in stays in `Sources/`.
  It also holds what both apps' settings decide around the place: whether
  sync can move to the other place (`NoteSyncPlaceMove`: audio a Turn Off
  and Delete left, recordings only in the last place, or a count that
  can't be read, with its copy keys), turning on there
  (`NoteSyncPlaceTurnOn`: the Google sign-in, whether it still counts once
  it finishes, and the place and account put back when turning on fails;
  the Mac's `SyncTurnOnModel` passes it the controller's turn), Turn Off
  and Delete or Turn Off keeping every recording (`NoteAudioDownloadRun`,
  the Mac's `NoteAudioDownloadThenDelete`), deleting again what an
  unfinished Turn Off and Delete left in Drive
  (`DriveClient.deleteLeftovers`), and Drive's copy keys both apps say
  alike (`NoteSyncDriveCopy`, with the short status beside the place,
  `NoteSyncLine.shortCopyKey`).
- `Packages/QuillAITextCore/`: AI text rules shared with the iPhone app:
  spoken- and output-language checks, protected atoms, text chunking, the
  post-processing prompt policy, vocabulary parsing, the instruction-execution
  detector, the post-processing output validator (which also rejects a
  passage copied from the request, and a reply that only repeats itself,
  #1073), what a repeating reply is (`RepeatedText`, with
  `RepeatedTailDetector` to stop one as it is written), when an on-device
  model hears a transcription piece again in halves and what text it keeps
  (`TranscriptionPieceReply`, the Mac's local models and the iPhone's Gemma and
  Qwen3-ASR), the space a model puts between a number
  and its Korean unit (`KoreanUnitSpacing`, #1055, taken out of cleaned text
  and generated summaries), the prompt data envelope,
  the local-model token budget, transcript cleanup (its prompt, splitter,
  and the chunk runner, which can take the model's own token counter and
  then splits again any chunk whose counted prompt doesn't fit; a chunk
  whose cleanup loses a number or name is asked about once more, one chunk
  in four at most, and a chunk that fails its checks keeps its original
  text, `originalChunkCount`, so the run fails only when no chunk could be
  cleaned), which cleanup errors try the fallback model
  (`PostProcessingFallbackPolicy`), and what a failed cleanup stores: its
  issue (`PostProcessingError.userIssueRecord`, which imports
  `QuillUserIssueCore`; a partly cleaned note's is
  `PostProcessingChunkResult.userIssueRecord`, and it counts as cleaned) and
  its outcome
  (`AIProcessingOutcome.afterPostProcessingFailure`). Cleanup requests, the
  fallback model choice, and Edit Mode stay in
  `Sources/PostProcessingService.swift`.
- `Packages/QuillUserIssueCore/`: the stored user-issue record (codes,
  severity, context, the provider diagnostic code allow-list) and its
  persisted status string (`user-issue:v1:`). It also decides how an issue
  reads on screen, for both apps: the copy keys for each code
  (`QuillUserIssueCode.copy(for:)`), the recovery action and its button key,
  and the detail rows (`QuillUserIssueRecord.presentation(localize:)`). Each
  app translates the keys with its own String Catalog. It imports no other
  shared module; `QuillAITextCore`, `QuillSummaryFormatCore`,
  `QuillSummaryGenerationCore`, and `QuillNoteCore` import it. The Mac's
  catalog lookup, the error constructors, and the issue views stay in
  `Sources/QuillUserIssue.swift` and `Sources/QuillUserIssueView.swift`.
- `Packages/QuillSummaryFormatCore/`: the stored meeting-summary format
  (envelope, content, attempt, calendar context, source fingerprint, Markdown
  rendering, and the text search reads,
  `MeetingSummaryContent.searchableText`), the summary source both apps build from a
  note's transcript and matched event
  (`MeetingSummarySource(transcript:calendarMatch:languageContext:)`, which
  imports `QuillNoteCore`), and summary editing (what counts as an empty row, dropping
  empty rows, adding and removing rows, when New Item gives way to the row
  being typed in, the save delay, what a saved summary that changed does to
  the draft (`MeetingSummaryDraftUpdate`), saving an edit, reverting to the original, keeping done
  states, and keeping rows on a same-text regeneration). Fields, focus, and
  carets stay in each app.
  The attempt's on-screen details stay in `Sources/MeetingSummaryModels.swift`.
- `Packages/QuillSummaryGenerationCore/`: how a meeting summary is made: the
  prompts, chunking (which, like cleanup, splits again any chunk whose
  counted prompt doesn't fit) and merging (repeated items
  dropped, and the same sentence in several lists kept in one, #1052; a merge that is cut off, can't be read, or repeats itself joins
  the partial summaries without the model, after a chosen fallback had its
  try, and a chunk that repeats itself is split once, #1050; for a local
  model, on both apps, the items are joined without the model, which then
  merges only the overviews, #1068; a reply in the
  wrong language is asked for once more, #1056),
  the strict draft decoder,
  evidence repair and output checks, the summary errors, a summary of a
  transcript with speakers (`MeetingSummarySpeakers`, #190), which failures
  try the fallback model (`MeetingSummaryFallbackPolicy`), and the order a
  cloud request tries its models in (`MeetingSummaryCloudModelOrder`:
  resting models skipped, the chosen model's error reported when both
  fail). Model requests, setting cooldowns, and falling back between cloud
  and local stay in
  `Sources/MeetingSummaryService.swift`, which plugs into the generator as
  its draft requester.
- `Packages/QuillProviderCore/`: model rules shared with the iPhone app: the
  quick model panel's tabs and their copy keys (`ModelFeatureTab`), the
  order models are listed in, the smallest download first
  (`ModelListOrder`), the
  request Cohere Transcribe takes on the device, with its languages and
  longest clip (`CohereTranscribeRequest`), the
  cloud and local model lists and capabilities, rate-limit cooldowns, the
  temperature capability cache, the request transport, provider URL checks,
  the API key check, the cloud transcription failure categories and retry
  policy, the subtitle credits dropped from a reply to silence
  (`SubtitleCreditMatcher`), what a failed key check says
  (`CloudAPIKeyCheckCopy`), the cloud transcription request and reply parser, whether a saved
  cloud or local AI transcription job resumes, starts over, or waits for a
  retry under the current settings (`CloudTranscriptionResumeDecision`; the
  Mac fills its identities in `Sources/CloudTranscriptionResumeIdentity.swift`),
  and which model it resumes on: the model picked for that note only when the
  job saved one, else the selected model (`CloudTranscriptionResumeModel`, #784),
  the realtime
  session rules (WebSocket URL, connection request, `session.update`), the
  chat completion request and sending it (`ChatCompletionClient`: the reply's
  text, or why it failed: a timeout, a 429 with its cooldown and whether it
  is daily, another status with the provider's code, an unreadable reply, or
  one cut off at its limit; each caller says which statuses pass, which code
  is kept (`ProviderErrorCodeRule`), and whether a cut-off reply is reported),
  and cloud consent (#693): the per-origin grants
  (`CloudConsentLedger`), which providers a set of saved keys goes to and
  what withdrawing one clears (`CloudConsentTargets`), asking them one at a
  time and checking the change again on the last Agree
  (`CloudConsentSequence`), the settings'
  consent rows (`CloudConsentRow`: a provider, and the date it was agreed to
  or not yet), which provider clearing
  a key withdraws (#723), and the copy keys for the prompt, the consent
  rows, and withdrawing (`CloudConsentCopy`). Each app still sends a
  transcription with its own transport and logging, reads its reply, rests a
  rate-limited model, and runs the
  realtime socket itself, and draws its own consent prompt. Cooldowns, the
  temperature cache, the Groq model migration, and the consent grants read
  and write `UserDefaults`. API keys and the rest of the settings stay in the app.
- `Packages/QuillAudioLevelCore/`: the recording meter level and waveform bar
  heights, the levels a note's waveform keeps, how many bars of a fixed
  width fit a card, where each draws, and how many show as played, and the
  recording input hints (`RecordingInputHintState` with
  `RecordingQuietInputDetector` and `AudioBufferStarvationDetector`: the
  one-time "Are you talking?" hint and the input-lost warning; the
  iPhone-only storage-low warning; their copy keys, and
  `RecordingNoticeSeverity`'s levels and symbols), shared with the iPhone app. Reading RMS from the capture,
  the locking around it, and the recording overlay's drawing stay in `Sources/`;
  a note's bars draw in `QuillNoteUI`.
- `Packages/QuillAudioFormatCore/`: the canonical recording file (16 kHz mono
  16-bit PCM with the 44-byte WAV header), shared with the iPhone app: the
  header, validation, the canonical copy of other PCM WAV layouts, and how
  much of a cut-off recording can be read, and whether audio has no sound at
  all (`CanonicalPCM16WAV.isSilent`, #959: the Mac doesn't send such a chunk
  to a Local AI model, and drops Native Whisper text timed well
  inside silence, `isTextTimedInSilence`, #960; the recording keeps its silence), and
  where a piece heard again in halves is cut (`quietMiddle`, #1073), and the
  pause a piece ends in (`lastPause`). It also holds the audio import
  rules (#308 on the iPhone): the import file types
  (`AudioImportFileTypes`), an imported file's recording time
  (`AudioFileRecordingTime`: its embedded date read as the end, or as the
  start for Voice Memos), and the AVFoundation decoder that turns any
  file the system reads into the canonical recording
  (`CanonicalAudioFileConversion`; the Mac uses it for on-device
  transcription of an import). Recording, journaling, recovery, chunking,
  and the import sheet stay in `Sources/`.
- `Packages/QuillSpeakerPipeline/`: finding speakers in a recording (#190)
  with FluidAudio, for the Mac's `quill-speakers` helper and the iPhone app.
  The Mac app never links it (FluidAudio needs macOS 14); only the root
  `Package.swift` builds it, which is why that package says macOS 14 and
  iOS 17. FluidAudio is pinned by commit there, with only its `Diarizer`
  trait.
- `Packages/QuillNoteCore/`: note data and rules shared with the iPhone app:
  a note's speaker labels (`NoteSpeakerLabels`, #190: the model's speakers and
  timed words put on the note's own transcript, corrections, and
  `fitted(to:)`, which moves them to an edited or new transcript), the speaker
  models' files, download, and checks (`SpeakerLabelModel`,
  `SpeakerLabelModelStore`, `SpeakerLabelModelInstaller`), finding a note's
  speakers (`NoteSpeakerRun`: one note at a time, waiting for the models'
  download, progress, cancelling, and what the note is told; each app's
  `Steps` read the recording and transcript, run the models, and save, so
  storage, audio holds, background time, and asking before a mobile-data
  download stay in the apps), how a recording
  goes through them (`SpeakerPipelineRules`: two-minute windows cut at a
  quiet moment, the model's language, and the 80% word-time check), what is kept
  for a note (`NoteSpeakerRecord`: the labels and the speakers its summary
  used, each with the time it changed, so the later one wins; it syncs as the
  note's `speakers` bytes, so keep its keys), the names offered while naming
  one (`NoteSpeakerNameSuggestions`), and the menu, confirmations, names, and
  reasons the speakers can't be found (`NoteSpeakerCommand`,
  `NoteSpeakerConfirmation`, `NoteSpeakersUnavailable`; both
  apps find, show, and correct speakers),
  how a note's date reads in a list row, its detail, and as an untitled
  note's name (`NoteTimestampFormatter`), a title as one line wherever it
  shows, is saved, or names a file (`NoteTitleText`: each run of line
  breaks becomes one space, ends trimmed; a calendar event's suggested and
  applied titles read through it, #361), what a note's title field shows
  and when it saves on both apps (`NoteTitleEditorState`, #697: a title
  changed elsewhere replaces the draft only while it has no edit of its own;
  each app draws its field and decides when to commit), how the note list's
  search compares (`NoteSearchQuery`: case and accents ignored, and
  line breaks too in titles on the Mac, or any run of spaces and line breaks
  everywhere on the iPhone) and what it reads (`NoteSearchFields`: the title,
  the event's title, the transcript, and the summary; each app keeps its cache
  and loading), how its audio time reads
  (`NoteAudioDuration`: `m:ss` or `h:mm:ss`), the tags on its detail meta line
  (`NoteMetaTags`: LOCAL/CLOUD or Audio only, CTX, LLM, the fixed language,
  and their spoken words), the notices above its transcript
  (`NoteTranscriptNoticeGroup`, #697: which show, none while a retranscription
  or cleanup runs, several folding behind "+N" on the leading one, and
  their copy keys), and the calendar match record
  (`CalendarEventMatch` and its attendee, source, title state, and provider),
  which syncs as a note's `calendarMatch` bytes, so keep its keys and raw
  values; a calendar event as both apps read it (`CalendarEvent`, with the
  Apple attendee mapping `AppleParticipantData`), which event a recording
  matches (`CalendarEventMatcher`), how events from several calendars merge
  (`CalendarEventMerger`), how a calendar settings list groups calendars by
  account (`CalendarSourceGroup`: accounts in first-seen order, titles in
  Finder order, quill-universal-private#347) and a calendar color's
  `#RRGGBB` (`CalendarColorHex`), what the list's Select All button does
  (`CalendarBulkSelection`: the note list's `NoteSelectAllAction` rule,
  touching only the listed calendars), and which meetings get a reminder to record and
  when (`CalendarRecordingReminderPlanner`: the notification identifiers,
  lead times, and the five-minute grace; reading calendars, notifications,
  and settings stay in each app), which notes look for their event again
  after the recording, apart from meeting reminders (`CalendarMatchLookup`:
  no event yet; the past 14 days on launch or coming forward, at most every
  15 minutes, and on a calendar change, at most every minute, a change within
  the minute looking once when it ends (`waitBeforeLookup`, #848); opening a note checks it at most every
  5 minutes, and a deleted event gives way to the one now at that time) and when a
  note's calendar title suggestion shows, even beside its own title
  (`CalendarTitleSuggestion`, #832; when to look stays in each app); and what the note list's Select All button does
  (`NoteSelectAllAction`: Deselect All once every selectable visible note is
  selected), what its selection-mode header button reads
  (`NoteSelectionExitAction`: Cancel once a note is selected, Done
  otherwise), and what a note's transcript is after an edit
  (`NoteTranscriptEdit`: clearing it clears the raw transcript too, so a
  cleared note shows, summarizes, and syncs as empty on both apps), and how a
  note's synced post-processing status reads (`NoteMachineStatus`: importing,
  recording, transcribing, recovered, failed, or finished, and whether an
  empty transcript is still to come or was cleared and stays editable), with
  its status parsers and the one interrupted-transcription placeholder check
  (`NoteMachineStatus.isTranscriptionPlaceholder`, #720), how a note
  list row reads from that status and the work running for it
  (`NoteListRowState`: its status, which dot it draws, its preview line,
  its Audio only and Summary badges, and the state VoiceOver reads; #697;
  a failed retranscription that kept its text reads as done, its banner
  saying the retry failed, quill-universal-private#432),
  whether it can join the list's selection (`NoteListRowStatus.joinsSelection`),
  how a recording's running time reads (`RecordingElapsedFormat`: `m:ss`,
  then `h:mm:ss`, paused time not counted),
  with a recovered recording's description keys
  (`RecoveredRecordingContext.descriptionLocalizationKeys`), what Save Files
  offers and names (`NoteExportPlan`: blank text isn't offered, a stale
  summary is flagged, `<name>-summary` and the 255-character limit), the
  delete confirmation's copy (`NoteDeletionConfirmation`), and how long
  Recently Deleted keeps a note and the days a row shows
  (`RecentlyDeletedPolicy`; the Mac's list split stays in `Sources/`). Each
  app writes the export files and runs the delete itself. It imports
  `QuillUserIssueCore`; the status text and recovery file work stay in
  `Sources/`. Reading a
  note's recording times, its title, and the preview's localized text stay in
  `Sources/NoteListRowDisplayData.swift`, and each app keeps its own selection
  state.
- `Packages/QuillNoteUI/`: SwiftUI note screens shared with the iPhone app
  (#697), built for macOS and iOS. So far: the note toolbar's state table
  (`NoteToolbarState`, the #690 rules for both apps), what a note gives its
  summary buttons (`NoteToolbarSummaryInput`: the transcript, the summary kind,
  and whether ✨ and ↻ can run, #782; whether they can be pressed at all,
  `NoteSummaryReadiness`), when it hides (recording, comparing, or editing
  with the on-screen keyboard up, `NoteSoftwareKeyboard`), and its view
  (`NoteFloatingToolbar`);
  the one-line notice banner (`NoteBanner`, its
  "+N" and close buttons, its info button (`NoteBannerDetails`), a
  prominent action, and its surface, #744: the Mac's
  `QuillStatusBanner` forwards to it); the work status (`NoteWorkStatus`:
  every transcribing, post-processing, summarizing, waiting, cancelling, and
  paused state, its copy key, indicator, reason, and progress, and the
  toolbar's work labels, read from the same table) and its views
  (`NoteWorkStatusView`, `NoteWorkStatusOverlay`, `NoteWorkStatusIndicator`);
  the note detail's meta line (`NoteDetailMetaLine`: the date, the
  chips with a dot between them, and the recovered ↻, in the same colors on
  both apps, #736 step 9); the Summary tab's shared parts
  (`NoteSummarySections`, `NoteSummarySection`, `NoteSummaryBullet`,
  `NoteSummarySourceButton`, `NoteSummaryEditedMarker`, with spacing in
  `NoteSummaryLayout`; each app keeps its rows and editing, #736 step 9);
  the empty states (`NoteEmptyState`: the symbol in a light disc, a title,
  and a detail, in a hero, standard, or quiet style, with its copy keys in
  `NoteEmptyStateCopy`, #697);
  the two-line settings row with one button (`QuillTwoLineActionRow`, the
  consent rows on both apps); the calendar title suggestion row with Apply and
  close, drawn as a `NoteBanner` like the other notices (`NoteCalendarTitleSuggestionRow`, #832); a note's two tabs (`NoteContentMode`,
  drawn by `NoteContentTabs`: the system's `.tabs` picker on macOS 27 and
  iOS 27, its look before them, #978) and the
  summary field being edited (`NoteSummaryField`); the whole Keep/Use
  comparison after a retranscription or a summary regeneration
  (`NoteComparisonView`, #982: two equal neutral cards, each with its own
  button, side by side unless the window is compact, where the card's titles
  switch sides, the new one first, and the screen floats the button with
  `noteComparisonFloatingButton`; the landing, when the app passes one; its
  copy keys in `NoteComparisonCopy`) and the changed
  words it marks in a transcript (`NoteTextChanges`: none past 40% changed),
  as turns when the note shows its speakers (`NoteTranscriptComparison`, #985:
  the new side with the speakers fitted to it) and in a
  summary (`NoteSummaryComparison` with `NoteSummaryMarks`, #992: an item
  alike on both sides by its words, the rest whole);
  a picker of a few choices without the accent color
  (`quillChoicePickerStyle`, #992);
  each app draws a side's content and saves the choice; the note audio waveform's bars
  (`NoteAudioWaveformBars`) and its card in the Mac's look on both apps
  (`NoteAudioPlayerCard`: the glass play button, 44 pt on iOS, the bars
  and time in `NoteAudioTimelineRow`, and a slot for the Mac's volume
  button; `NoteAudioCardSurface`,
  `NoteAudioCircle`, and `NoteAudioTimeText` also draw the download bar,
  `NoteAudioDownloadCard`: its button and ring, the flat bars, and a slot for
  the length or the Mac's reason;
  playback, seeking, and downloads stay in each app); the layout helper `QuillWidthClass`, which turns a container's width
  into compact, regular, or wide, so screens lay out by width, never by
  device model; and the note layout rules (`QuillNoteLayout`): the window's
  width and height decide whether the list sits beside the note (wide and
  not compact height), and so which recording control shows
  (`QuillRecordingControl`: the floating Record button beside the list,
  the recorder bar otherwise, quill-universal-private#306), and the note column's own width decides its side
  margins and body maximum width; the work-status capsule sits in the
  middle of the visible note area at every width. Each note's transcription work is one
  `NoteWork` on a `NoteWorkBoard` (#768), on both apps: the Mac's
  `AppState` sends it a `NoteWorkEvent` wherever the work changes, each
  note with its own cleanup split (`send(_:for:stage:)`,
  `setStage(_:for:)`), and the Note Browser's empty body, capsule, tab
  indicator, and toolbar read it. The Mac uses only the layout's list
  column width; its note column keeps its own margins. Each app passes the note's state, its localized
  strings, and the actions; the views hold no app state and run no work.
  A transcript with speakers shares its small parts (`NoteSpeakerName`,
  `NoteSpeakerChip`, `NoteSpeakerDot`, `NoteSpeakerOverlapBadge`, `NoteSpeakerColorButton`,
  `NoteSpeakerColorPalette`, #190).
  Platform differences stay in small `#if os` branches. The Mac's note
  window, shortcuts, and the work itself stay in `Sources/`.
- `Packages/QuillDesignTokens/`: design tokens shared with the iPhone app
  (#623): spacing and radius scales, the issue colors (the warning one darker in
  light mode), the speaker colors (`speaker-1` to `speaker-12`, #190), the status colors (system red; orange and green darker in light mode for 3:1, the system colors in dark), the note page
  background (the Mac's note colors on both apps, #697), the iPad list column's
  background (`surface-sidebar-iphone`, quill-universal-private#306), the tints (glass,
  toolbar, hairline, banner, chip, row hover, selection and badge, empty disc,
  record ring, and the accent tints), the glass, status, banner, record,
  iPhone record, and selected-row shadows (the last two per appearance),
  the status wash, settings card, and summary bullet opacities, the text
  styles (note title, transcript, row, banner, meta line, work status,
  summary section title, and a settings row's body and caption:
  a fixed size on the Mac, Dynamic Type on iOS;
  draw a style with `quillTextStyle(_:)`, which also applies its
  per-platform tracking and scales the meta line from its Mac size on iOS),
  the control sizes (note toolbar, status progress, touch minimum, note
  row, checkbox, status dot, empty disc, record button, close button,
  search field, summary bullet; a value per platform where they differ),
  the note layout sizes (`QuillLayoutSize`: list column, 280 on the Mac and
  320 on iOS (quill-universal-private#306), the Settings sidebar, 180 on
  the Mac and 150 on iOS (quill-universal-private#303), note side margins,
  body maximum width, and the Mac Summary tab's width and bottom room), and
  the width breakpoints (#697).
  `Tests/QuillDesignTokensTests.swift` checks them against
  `docs/design-system/tokens.json`; change both together.
  `QuillNoteUI` imports it and `QuillAudioLevelCore`.
- The Makefile builds each shared module as its own Swift 6 module before the
  app and every test executable; the root `Package.swift` exposes them to the
  iPhone app in the same language mode.
  Resolving that package also downloads Sparkle, which the iPhone app never
  builds or links.
- `Tests/`: dependency-free executable and grouped full-source tests.
- `.github/workflows/tests.yml`: sharded pull-request verification.
- `.github/workflows/release.yml`: official notarized Developer ID release.
- `.github/workflows/self-signed-release.yml`: retired self-signed release; do not dispatch.
- `.github/workflows/manual-release.yml`: manually published prerelease builds.
- `.github/workflows/dev-release.yml`: signed development release workflow.

## Working rules

- Search with `rg` or `rg --files` before editing.
- Preserve unrelated changes in a dirty worktree.
- Keep changes narrowly scoped and work through a branch and pull request.
- Do not push directly to `main`.
- Do not push, open a pull request, merge, tag, publish a release, dispatch a
  workflow, or move the `dev` tag without explicit authorization for that action.
- Do not change versions, release notes, signing, notarization, updater assets,
  or release workflows during ordinary maintenance.
- Avoid adding dependencies when the standard library or existing frameworks
  are sufficient.
- Production sources are discovered automatically by the Makefile. Every test
  source must be compiled and executed exactly once by the existing shard wiring.

## Shared core with the iPhone app

Logic both apps need lives once, in `Packages/`, and the iPhone app loads it
from this repository at a pinned revision. Change it here; never copy it.

- Keep code in `Packages/` free of Mac-only types. Conversions to and from
  `PipelineHistoryItem` stay in `Sources/` as extensions.
- A change to shared code changes the iPhone app when it next moves its pin.
  Keep record shapes and synced bytes compatible, and say in the PR when shared
  behavior changes.
- Anything in `Packages/` is public under this repository's MIT license.

## Verification

Run before handing off code changes:

```bash
make check
git diff --check
```

`make check` validates plist, entitlement, shell, and YAML files, then runs the
complete Core, Recording, Transcription, and App State test suite. Two
`make check` runs (from two worktrees) can run at once: the two full-source
runners hold a `lockf` lock on `/tmp/quill-full-source-tests-<uid>.lock` and take
turns, because UserDefaults are shared across processes. Standalone tests
that touch `UserDefaults.standard` aren't covered by the lock. For a local
development app bundle build, the Makefile signs with the first valid Developer ID
Application identity in the login keychain (official releases are signed and
notarized in CI). If several are valid, pick one by hash from
`security find-identity -v -p codesigning`:

```bash
make ARCH="$(uname -m)"
make ARCH="$(uname -m)" CODESIGN_IDENTITY=<sha1>
```

Do not claim end-to-end behavior is verified from compilation or unit tests.
Changes involving audio capture, global shortcuts, Accessibility, Screen
Recording, clipboard or paste behavior, updater behavior, or a signed app
require documented manual verification before merge. Do not trigger permission
prompts or change system permissions without approval.

Every deterministic bug fix should include a focused regression test. Tests
must use synthetic fixtures and mocked or local dependencies; they must not call
live AI providers.

## Protected release contracts

The current official update path is `.github/workflows/release.yml` (Developer ID,
notarized, since v1.0.0). Preserve all of these contracts:

- Official releases are signed with the team's Developer ID Application identity
  and both the app and DMG are notarized and stapled. Do not ship an official
  release with another identity; switching identities makes existing users grant
  macOS permissions again.
- `.github/workflows/self-signed-release.yml` and the self-signed `Quill` identity
  are retired and must not be dispatched for stable releases. Local builds use
  Developer ID too; the self-signed certificate is no longer kept.
- Google Calendar OAuth client ID and secret are passed to both app and DMG builds.
- Official releases generate and sign a Sparkle `appcast.xml`.
- Official releases publish both `Quill.dmg` and `appcast.xml`.
- Stable versions and build numbers remain monotonically increasing.
- Stable release workflows share the `quill-official-stable-release` lock.
- Manual releases remain prereleases and are not used by Sparkle automatic updates.

## Privacy and security

Quill handles highly sensitive user data. Never commit, print, upload, or place
in test fixtures:

- API keys, signing credentials, Google Calendar OAuth secrets, or `.env` contents.
- Real audio or transcripts.
- Screenshots or screen-capture payloads.
- Selected text or clipboard contents.
- Window titles, application context, prompts, or pipeline-history exports from
  a real user session.
- Private provider URLs, usernames, or identifying filesystem paths.

Use invented synthetic data in tests. Do not inspect `.env`. Never add telemetry,
crash reporting, persistent logging, or additional data transmission without
explicit approval. New logs must avoid user content and secrets. Treat transcripts,
selected text, screenshots, provider responses, and imported files as untrusted input.

Changes to provider requests, prompt construction, storage, permissions,
clipboard handling, Accessibility APIs, update verification, signing, or GitHub
workflows are high risk and must be called out in the pull request.

## Definition of done

A change is complete only when:

- The requested behavior is implemented with no unrelated edits.
- Relevant regression tests were added or the no-test reason is documented.
- `make check` and `git diff --check` pass.
- Required manual verification is complete before merge or clearly marked pending.
- Privacy, permissions, migration, updater, and release impact are described.

## Code review rules

- Flag any new path that can log, persist, export, or transmit user content or
  credentials without a clear opt-in and redaction boundary.
- Flag changes that weaken exact shortcut matching, clipboard restoration,
  update validation, Sparkle compatibility, signing, or permission handling
  without a regression test and a documented safe path.
- Treat workflow changes as sensitive because code executed from `main` may
  access signing, OAuth, and release credentials.
