# Changelog

All notable changes to Quill are documented here.

This project uses semantic versioning for public releases. Use `MAJOR.MINOR.PATCH`, where:

- `MAJOR` changes include breaking behavior or major compatibility changes.
- `MINOR` changes add user-visible features and improvements.
- `PATCH` changes fix bugs, polish existing behavior, or make small internal improvements.

## [1.12.0] - 2027-01-03

### Added

- **Keep AirPods' microphone ready.** Short dictations no longer lose their first words. Turn it on in Settings › Input; it is off by default and needs macOS 26 or later and AirPods with the high-quality microphone mode. Music may stutter with apps that adjust your Mac's sound.

## [1.11.0] - 2027-01-02

### Added

- **Set every model from the note window.** The model button opens a panel for transcription, cleanup, summaries, and speakers: turn each on or off, pick its model, or download one.
- **Cohere Transcribe 2 Nano transcribes on your Mac.** It is a 473 MB download that is small, fast, and accurate in 14 languages, including Korean and English.

### Changed

- **Model lists start with the smallest download.** Models on your Mac come first, and cloud models are at the bottom.
- **With transcription off, the model button says "Record only".**

## [1.10.2] - 2027-01-01

### Changed

- **Deleting a summary says first that it can't be undone.** It is then deleted at once, without a Cancel button afterwards.

### Fixed

- **A model on your Mac stops as soon as it only repeats itself.** Transcription, cleanup, and summaries used to wait for the whole repeated reply.
- **A long transcript scrolls to its end.** The last lines no longer hide behind the toolbar.

## [1.10.1] - 2026-12-29

### Changed

- **Cleanup and summaries on your Mac are about twice as fast.** This is for Gemma 4 and Qwen3.5, with no new download.
- **Qwen3-ASR transcribes about a third faster** on Macs with 16 GB of memory or more.
- **A long meeting's summary keeps more of what was said.** With a model on your Mac, Quill now joins the parts of a long summary itself, so fewer points are lost. The lists can be longer.
- **Summaries read like notes.** Key points, decisions, tasks, and open questions are short notes, and the same thing no longer shows in several lists.

### Fixed

- **Long meetings are summarized again.** One part the model couldn't write used to throw the whole summary away. Now that part is tried again in smaller pieces, and Quill says so if something is still missing.
- **A long note keeps its cleanup.** When one part failed its checks, the whole cleanup was thrown away. Now only that part stays as it was transcribed.
- **A model that repeats itself no longer fills your note.** Quill tries that part again, or keeps the original text.
- **Numbers and Korean units stay together.** Models on your Mac wrote "11 월 26 일" for "11월 26일".
- **A summary in the wrong language is asked for once more** instead of failing.
- **VoiceOver reads the menu bar's chosen items as checked.**

## [1.10.0] - 2026-12-25

### Added

- **Google Drive sync in setup.** The first setup can now turn on sync with Google Drive as well as iCloud, and shows what is stored there first.

### Changed

- **A new setup, one question per screen.** Every model that runs on your Mac is listed when you choose how speech becomes text, and optional steps have Later. If macOS reopens Quill after you allow Screen Recording, setup goes on from the same step. To see it again, choose Re-run Setup in the menu bar.
- **Connecting AI tools (MCP) is no longer part of setup.** Turn it on in Settings.
- **Turning on sync sends less.** Notes that iCloud or Google Drive already has, just as they are on this Mac, aren't sent again.

### Fixed

- **A long dictation with decimals or web addresses is cleaned up again.** Quill could split it inside one, such as 3.5 or example.com, and then the cleanup was thrown away.
- **Cleanup works with a long vocabulary.** With about 200 terms or more, a dictation could be left without cleanup.

## [1.9.1] - 2026-12-24

### Changed

- **See what sync is moving.** While notes and recordings sync, arrows show how many are going up and how many are coming down.
- **Google Drive changes show up within half a minute even behind other apps.** Quill used to check every five minutes while another app was in front.

### Fixed

- **A deleted note could stay in Google Drive.** When Drive held two copies of a note, deleting it could be undone while Quill put the copies together.
- **The message for a recording that isn't on this Mac yet now says sync.** It used to say iCloud sync, even with Google Drive.

## [1.9.0] - 2026-12-23

### Added

- **Sync through Google Drive.** When you turn sync on, choose iCloud or Google Drive. With Google Drive, notes and recordings go to a folder in your Google Drive that only Quill can open, so they match on your Mac and iPhone signed in to the same Google account. Quill asks only for that folder and never reads your other Drive files. Only one place syncs at a time.
- **Download recordings before turning sync off.** When some recordings aren't on this Mac, Turn Off Sync offers to download them first.

### Changed

- **A simpler Sync page.** Choosing where notes sync is a short list with a checkmark, and while sync is on, one line shows where, how it's going, and for Google Drive the account.
- **Google Drive changes show up within half a minute** while Quill is in front. Behind other apps, Quill checks every five minutes, and right away when you come back to it.

### Fixed

- **Google Calendar no longer asks you to reconnect after the Mac wakes.** When the Keychain couldn't be read for a moment, a working account showed "needs reconnecting".


## [1.8.1] - 2026-12-19

### Changed

- **A cleaner app icon.** The same Quill icon, with a smooth outline, an even background, and no stray mark in the corner.

### Fixed

- **One press stops a recording you started from the menu bar.** The first press of the toggle shortcut now stops it. Before, that press did nothing.
- **Edit Mode is ready for selected text in Chromium browsers and Electron apps.** While Edit Mode is on, Quill asks browsers such as Chrome and Edge, and apps such as VS Code, to share the text you select. It turns that off again when you turn Edit Mode off or quit Quill, unless VoiceOver is on.
- **Cleanup no longer pastes long passages it was only shown.** When the AI model repeats 12 or more words in a row from Quill's instructions or from what's on your screen, Quill uses your dictation as transcribed instead.
- **Fewer made-up subtitle credits.** When nobody spoke, cloud transcription no longer returns a subtitle credit in more languages, Korean included.
- **A provider's rate limit lasts a day at most.** An extremely long one could make Quill quit unexpectedly.
- **The recording waveform stays flat in silence.**


## [1.8.0] - 2026-12-19

### Added

- **See what changed before you choose.** After you transcribe a recording again or make a new summary, Quill shows the current and the new version as two equal cards, each with its own button, and marks what differs. In a summary it marks the changed words, whole items that are new or very different, and a changed owner or due date. When two transcripts differ too much, nothing is marked.
- **Speakers stay in the transcript comparison.** A note with speakers compares with its speakers on both sides and opens with them after you choose. If the new transcript is too different to keep them, Quill says so first.
- **AI tools can read who said what.** With AI Tool Connection on, a tool that reads a note also gets its speakers' names and turns, unless you hid them.

### Changed

- **A calmer, more current look.** A note's Transcript and Summary tabs and the choices in Settings and Save Files are neutral glass on macOS 27 instead of blue blocks. Settings options are small switches lined up on the right, a summary's action items have round checks that turn gray when done, and the calendar lists and Save Files use the same round check as selecting notes.
- **Small text is easier to read.** Nothing in the Note Browser is smaller than 10 points anymore.

### Fixed

- **Hidden speakers stay hidden when you undo.** Undoing a correction after Hide Speakers no longer shows the speakers again.
- **Windows open without a focus ring.** With keyboard navigation on, windows, sheets, and popovers no longer open with a ring around their first control. Tab still moves there.


## [1.7.0] - 2026-12-15

### Added

- **See who said what in a meeting note.** The speaker button on a note's Transcript tab finds the speakers in its recording on this Mac and shows the transcript by speaker, each turn with its time. Name speakers (calendar attendees and recent names are suggested), give them colors, merge or split them, and fix a turn's speaker, with undo. Click a time to play from there. Copy, Save Files, and summaries use the names. It needs macOS 14 or later on a Mac with Apple silicon, and asks before downloading its models (about 800 MB) the first time. Turn it off in Settings › Models.
- **Speaker labels sync with iCloud.** With iCloud sync on, a note's speakers and their names go with it to your other Macs, and to the iPhone once its app supports them.
- **Select across turns.** Drag, press ⌘A, or Shift-click to select text over several speakers' turns; copying it keeps the speaker names.

A summary made with a cloud AI provider now sends the speaker names along with the transcript.


## [1.6.3] - 2026-12-13

### Fixed

- **On-device transcription no longer makes up text for silence.** When a recording had a long stretch with no sound at all, Qwen3-ASR and Gemma could add a short reply nobody said, and Whisper could add a subtitle credit or a thank-you. Those stretches now give no text. The recording keeps its silence, length, and playback positions.
- **A long silence no longer makes a Qwen3-ASR 1.7B transcription fail.** The model could get stuck on a silent stretch, and the whole recording ended up without a transcript.

Quiet background noise without speech can still produce a few made-up words.


## [1.6.2] - 2026-12-13

### Changed

- **Recordings you start inside Quill no longer type into other apps.** A recording started from the menu bar, the Note Browser's record button, a meeting reminder, or an AI tool no longer turns the selected text in the app in front into an Edit Mode instruction, and doesn't paste or copy its transcript when it stops. Its note opens as before. Recordings started with a dictation shortcut work as they did.
- **Quill follows your accent color.** Selection rows, notices, badges, and icons that stayed blue now use the accent color set in System Settings › Appearance.
- **The calendar title suggestion looks like the note's other notices.** It is a one-line banner with a gray calendar icon, the suggested title, Apply, and a close button.
- **Settings reads more consistently.** Every page starts with its first card, without a large page title. "Mute audio when dictation starts", "Enable Edit Mode", and "Remind me before meetings to record" are switches, like the other controls that turn a whole feature on or off.
- **The note's date line is easier to read.** The date, the dots between tags, and the tags are a step darker, and VoiceOver reads the whole line at once.

### Fixed

- **Note titles hold up better when they change on another Mac.** A title whose save failed is kept and saved again when the note closes, and a trailing space you were typing no longer saves over a rename made elsewhere.


## [1.6.1] - 2026-12-09

### Fixed

- **Imported recordings get the right time.** A file's embedded date is read as the time the recording ended, so the note and its suggested calendar event no longer land one recording length too late. Voice Memos files, which date the start, are still read as the start. Notes imported before this update keep their time. Importing the file again makes a new note with the right time and leaves the old note as it is.
- **The Cloud transcription list no longer offers Groq's models on another provider.** Groq's two Whisper models show only when the transcription address is Groq's. With another provider, the list shows only the model set in Settings. If you switched providers, check that this model is one your new provider serves.


## [1.6.0] - 2026-12-08

### Added

- **Connect more than one Google account for calendars.** Settings › Calendar lists each Google account on its own row with its own calendars, Sync Now, Reconnect, and Disconnect, and Add Google Account… connects another. Reminders, meeting titles, and the import sheet read every account, and an account that can't be read right now keeps its meetings' reminders until it can. Your current Google connection carries over as the first account.
- **Qwen3-ASR 1.7B for on-device transcription.** A larger, more accurate Qwen speech model, listed under Qwen3-ASR 0.6B.

### Changed

- **Qwen3.5 4B replaces Qwen2.5 7B for on-device cleanup and summaries.** If Qwen2.5 7B is installed, its row offers Update Now. Qwen2.5 7B keeps working while the new model downloads, and your choices move to Qwen3.5 4B once it is ready.
- **Installed local models can be updated.** A model whose files have a newer release shows "Update available" and keeps working until you update. Qwen3-ASR 0.6B offers this for its re-uploaded files.
- **Updated on-device engines** to whisper.cpp 1.9.6 and llama.cpp 1.1.1.

### Fixed

- **New downloads of Qwen3-ASR 0.6B work again.** Every local model now downloads the exact files Quill checks, so a re-upload on Hugging Face can't break a download.
- **Local transcription with the re-uploaded Qwen3-ASR files no longer fails** to start.


## [1.5.3] - 2026-12-04

### Fixed

- **A banner's button no longer gets cut off in a narrow note.** When the row is too narrow, the button moves into the banner's ⓘ details, and the details stay open while the row changes layout.
- **The first on-device transcription shows Whisper's progress.** The bar fills with Whisper's percent instead of waiting at the start until the transcript appears.
- **Long right-to-left titles open at their first words.** A Hebrew or Arabic title wider than its field shows its beginning, as on the iPhone.


## [1.5.2] - 2026-12-01

### Changed

- **Quill shows up in the Dock while it starts.** The Dock icon bounces until Quill is ready, and clicking it before setup is finished opens the setup window again.
- **Transcription progress reads the same everywhere in a note.** A cloud transcription that picks up again after you reopen Quill says "Resuming cloud transcription…", a retry waiting for Recover Again shows as running work, and only the status capsule animates.

### Fixed

- **Cancel ends a resumed first transcription cleanly.** Cancelling a cloud transcription that picked up again after you reopened Quill keeps the note's recording, offers Transcribe audio, and doesn't start again on the next launch.
- **Recover Again waits while a note's transcript is still being worked on**, so it can't reset a retry or cleanup that is running.


## [1.5.1] - 2026-11-27

### Changed

- **A failed retranscription now says so.** When ↻ Retranscribe fails, the note keeps its transcript and a warning banner above it says "Retranscription failed" with the reason. If the API key, quota, or provider setup is the problem, the banner has Open Provider Settings. Closing it carries over to your other devices, and a retranscription that fails on the iPhone shows on the Mac too. In the note list, the note keeps its transcript preview.
- **Several notices above a transcript fold behind +N** on the first one, whichever it is.

### Fixed

- **Note titles are one line on the Mac too.** A title pasted or applied with line breaks becomes one line, so it shows, searches, and syncs the same on the Mac and the iPhone.


## [1.5.0] - 2026-11-17

### Added

- **Double-tap Hold to Talk to lock recording.** With the new setting on (Settings › Shortcuts › Dictation Shortcuts), press Hold to Talk twice quickly and recording keeps going after you let go. Press it again to stop. Off by default, and available while the Hold to Talk shortcut is on.
- **Post-processing per shortcut.** Hold to Talk and Tap to Toggle can each follow the Post-processing switch (the default), turn it on, or turn it off (Settings › Shortcuts › Dictation Shortcuts). On needs an API key or a ready local model; without one, the shortcut follows the switch. Recordings started from the menu bar, the Note Browser, a reminder, or MCP follow the switch.
- **Insert into the original field.** With this setting on (Settings › Shortcuts › Clipboard), a dictation goes into the field where you started recording, even if you switched apps before it finished. If Quill can't confirm it went in, it doesn't paste twice and tells you to use Paste Again. Off by default, and needs Paste Automatically.
- **Calendar title suggestions arrive later too.** If you add the event or connect a calendar after recording, the note still offers the event's title, including an event added to Apple Calendar while Quill is open. The suggestion now also shows on notes you titled yourself, and has a close button; applying or closing it carries over to your other devices.

### Changed

- **Turning Context off during a recording** drops that recording's captured app context, so it isn't sent for cleanup or saved in the note. Test Context Prompt asks first while Context is off, and its description says a whole-screen capture can include other windows.
- **Settings › Calendar groups calendars by account.** Two accounts with the same name stay separate, and an account with no name shows "Other".
- **More of Settings is in Korean**, including Recording Overlay and the shortcut wording, and the menu bar's shortcut hints read naturally in Korean.

### Fixed

- **Download, Then Delete counts recordings of notes that don't sync yet**, such as a note still transcribing, instead of failing to check iCloud. A recording that can't be downloaded yet stops the delete.
- **Optimize Storage keeps working when one recording's iCloud copy can't be read.** Before, that one recording stopped every other recording from being removed from this Mac.
- **A recording whose iCloud copy can't be read no longer holds up the other notes' sync check.**
- **Optimize Storage picks recordings faster on Macs with many notes.**
- **Transcribing an imported file longer than about 37 hours with Local Whisper** stops with "The file is too long." instead of preparing a broken file.

## [1.4.0] - 2026-11-15

### Added

- **Optimize Storage.** A new Storage card in Settings › iCloud Sync. With it on, a recording you haven't played, downloaded, or transcribed on this Mac for a week is removed from this Mac and kept in iCloud. The note, transcript, and summary stay, and the recording downloads again when you play, retranscribe, or save it. It's off by default, needs iCloud sync, and turns off when sync does.

### Changed

- **Turn Off and Delete from iCloud keeps your recordings.** When some recordings are only in iCloud, Quill asks first and, by default, downloads them all before deleting. You can still delete without them. If there isn't enough space or a download fails, nothing is deleted.

### Fixed

- **Closed notices stay closed after Quill restarts.**
- **The sync status shows notes that couldn't sync before the first upload's progress.**
- **Quill opens even when two notes share the same ID.** Before, it could close right after launch.

## [1.3.1] - 2026-11-06

### Changed

- **Retranscribing with local Whisper shows progress from the start.** The note shows 0% right away, then moves up in steps while Whisper works.
- **Downloading a note's audio no longer starts playing it.** Press play when you're ready.
- **Waveform bars keep the same width in any window.** A wider window shows more bars rather than wider ones.

## [1.3.0] - 2026-11-03

### Added

- **Drop audio on the Note Browser.** Drag an audio file from Finder, or a recording from Voice Memos, onto the Note Browser to import it.
- **See what each note is doing.** The note list row shows the work running for a note (transcribing, cleaning up, summarizing), and cloud transcription shows its progress.
- **Cancel a retranscription** from the Note Browser toolbar.
- **Cloud consent.** Saving an API key for a cloud provider now asks you to agree to send audio and text to that provider (Send or Cancel). Settings lists each provider with the date you agreed; keys saved before this release show "Not agreed yet" and keep working. Withdrawing consent deletes that provider's API key (both keys, if they go to the same provider) and switches the features that used it to a local model or off. It can't be withdrawn while Quill is recording, transcribing, or importing. Clearing a provider's key withdraws its consent.
- **Notices stay dismissed on every device.** With iCloud sync on, dismissing a note's notice (post-processing warning, summary notices, "same transcript", "Nothing to clean up") on the Mac or iPhone dismisses it on the other too.
- **Pick any cloud model for a one-time transcription.** When transcription is off and you transcribe a note by hand, and when you import an audio file, the choice sheet lists every cloud transcription model from Settings. The picked model, cloud or Local AI, is also used if the transcription is interrupted and resumes.
- **Deselect All.** Select All turns into Deselect All once every note is selected.

### Changed

- Settings › Recovery is now **Settings › Recently Deleted**, the same name as on iPhone and iPad.
- In note selection mode, Done reads Cancel once a note is selected.
- Each recording's waveform is drawn against its own loud level, so quiet recordings no longer look flat.
- Create Summary stays in the toolbar, dimmed, on notes that aren't transcribed yet.
- Retranscribe stays visible, dimmed, while a note's audio waits to arrive from another device, and its help tag says why.
- Cloud models without a usable API key are dimmed in every model menu.
- Summary editing: each section ends in an empty row to type into, untyped rows are dropped, and regenerating identical text counts as unchanged.
- The light-mode warning color is darker for contrast.
- Fallback model pickers are labeled "Fallback Model".
- The API key check says why it failed.

### Fixed

- Typing into an empty transcript line no longer moves the text.
- Large non-WAV imports are split into parts for cloud transcription.
- Long meeting summaries split a part again when its prompt doesn't fit, instead of failing.
- The note toolbar's help tags show again.
- A recording reminder's calendar event stays on the note after transcription.
- The "Nothing to clean up" notice hides once the transcript is cleared, and dismissed Summary notices stay dismissed across notes.
- Quill no longer offers a retry that can't run while a note's audio hasn't arrived yet.
- Transcription replies with Infinity or NaN values no longer fail.
- A damaged sync payload can no longer read a true/false value as a 1970 date and delete a note.
- Notes whose transcription was interrupted read as transcribing in the title, list row, and detail instead of falling back to the date title.
- The transcription and import choice sheets show why a model can't be picked in Korean too, and say to download it in Settings.

## [1.2.2] - 2026-10-25

### Fixed

- A long meeting summarized with an on-device model, including an on-device fallback, is much less likely to fail with "Response cut off" while Quill combines the partial summaries. Quill now combines fewer partial summaries at a time so each step has room to finish, and returns to the earlier batch size only when the partials are too large to combine otherwise. Long meetings may take more combining steps, so their summaries can take longer.

## [1.2.1] - 2026-10-24

### Fixed

- Meeting summaries made with an on-device model (Gemma 4 E4B or Qwen2.5 7B Instruct) no longer fail with the "Summary format" reason. Quill now counts the prompt with the on-device model's own tokenizer, leaves the model room to finish (up to 6,144 output tokens), and gives each local summary step up to 7 minutes. Quill also constrains on-device models to the summary format, including when combining partial summaries of a long meeting, so a missing owner or due date, or quotation marks in the text, no longer break it.
- When a summary response from an on-device or cloud model is cut off before it finishes, the failure reason now says "Response cut off" instead of a format error.
- An on-device summary written in Korean, English, Spanish, French or German no longer drifts into Chinese partway through. Summary text in these languages no longer contains Chinese characters, so Hanja names are written in that language's script; source quotes still keep any Chinese characters spoken in the meeting.

## [1.2.0] - 2026-10-23

### Added

- **Fallbacks can use on-device models.** The post-processing and meeting summary fallbacks can now be None, a cloud model, or a local model such as Gemma. A local fallback also covers network failures and timeouts, and a local primary can fall back when its run fails. A local primary only falls back to a cloud model if you pick one for it in Settings; the picker explains what that model is sent.
- **Delete All in Recently Deleted.** Settings › Recovery › Recently Deleted Notes has a Delete All button that permanently removes every listed note after you confirm. Like Delete Now, it doesn't check iCloud first, so with iCloud sync on, a note restored on another device in the meantime is deleted everywhere.
- **Full-screen fallback for Context.** A new Context setting, on by default, captures the whole screen when the active window can't be captured. Turn it off to use only app and window details in that case.
- **Save for the transcription API key.** A Save button next to the transcription API key saves and checks the transcription URL and key, and shows when they work.

### Changed

- Settings model pickers all look and work the same way: each shows the model's size and whether it needs a download, any model can be picked, and a model picked before it's downloaded becomes active when the download finishes. If you close Settings without starting that download, the pick is dropped. The fallback pickers list every model and disable only the one already used above.
- The cloud model list matches upstream: `openai/gpt-oss-20b`, `openai/gpt-oss-120b`, `openai/gpt-oss-safeguard-20b` and `qwen/qwen3.8-27b`. On Groq:
  - Saved selections of `qwen/qwen3.6-27b`, which Groq retired, move to `qwen/qwen3.8-27b`.
  - Saved selections of `llama-3.3-70b-versatile`, `llama-3.1-8b-instant`, `meta-llama/llama-4-scout-17b-16e-instruct` and `qwen/qwen3-32b` move to `qwen/qwen3.8-27b` once.
  - `groq/compound` and `groq/compound-mini` are no longer listed.
- `qwen/qwen3.8-27b` is the new default Context model and default post-processing fallback. When it is also the post-processing model, the automatic fallback is `openai/gpt-oss-20b`.
- Deleting a note moves it to Recently Deleted right away, without the few-second Cancel banner. You can still restore it there for 30 days.
- Retranscribing a note that gives the same text saves it directly and says so, instead of opening the comparison.
- The default AI cleanup prompt is updated, so Settings notes that the default changed if you use a custom prompt. When the output language is automatic, cleanup keeps non-English dictation in the language it was spoken in, and a standalone reply such as "yes" is kept instead of being dropped.
- VoiceOver reads the recording's elapsed time.
- The note details row no longer shows a spinner; progress shows in the transcript and the toolbar.

### Fixed

- A failed or placeholder screen-context summary is no longer passed to AI cleanup as context. Cloud context requests are capped at 512 output tokens (2,048 for reasoning models), and an authentication, not-found or rate-limit error is no longer retried without the screenshot.
- A model that rejects the temperature setting is retried once without it, and Quill remembers that for that endpoint and model for 7 days.

## [1.1.2] - 2026-10-20

### Changed

- **API keys are kept in the login Keychain.** Provider and transcription API keys move from Quill's settings file to the macOS Keychain the first time this version runs. If you go back to an earlier version, enter your API keys again there; the keys you enter there move to the Keychain when you update again.
- Notes without a title are now named by when they were recorded, as the note itself already shows, instead of by the first line of their transcript. This applies in the note list, Recently Deleted, and delete and restore confirmations. A note still recording or importing is shown as "New Recording" or "Imported Audio" until it's done. AI tools still see the first line.
- iCloud sync wording says "devices" instead of "Macs".
- The calendar permission prompt now says when an event leaves your Mac: with its note, to your own iCloud when iCloud sync is on, or to an AI tool you allow in Settings › AI Tools.
- Korean text uses one consistent, friendlier speech level and the same words for transcription and for restoring deleted notes throughout the app.

### Fixed

- With iCloud sync on, Quill checks iCloud right before permanently removing a note from Recently Deleted, so a note restored on another device is kept instead of being deleted everywhere. A note waiting for that check shows 1 day left instead of 0.
- Meeting reminders keep working while the Mac is offline for up to about a day: they use the last saved Google Calendar events and pick up Apple Calendar changes, and calendars are checked again soon after the network returns.
- A dictation that pastes the original transcript because AI cleanup failed or its result wasn't used no longer shows a red failure mark.

## [1.1.1] - 2026-10-15

### Changed

- The Note Browser keeps the note you're reading when a new note arrives, such as a note synced from another Mac or a recording started by an AI tool. A recording you start yourself (with the shortcut, the menu bar, the Note Browser's record button, or a meeting reminder) still opens its note, and the note stays open after the recording stops. Imported audio opens its note too. If you dictate with the shortcut while editing a note in the Note Browser, that note stays open so the text lands in it.
- New notes fade into the Note Browser list and are briefly highlighted.
- The note header no longer shows a REC badge while recording, so it doesn't change layout when a recording starts or stops. The menu bar, the recording overlay, the note list, and the note itself still show that it's recording.
- The MCP server reports Quill's version when an AI tool connects, instead of always 1.0.0.

### Fixed

- **Open Note** in Settings › Recovery › Recently Deleted always opens the note, even after an earlier request was for a note that had since been removed.

## [1.1.0] - 2026-10-14

### Added

- **iCloud note sync (off by default, macOS 14 or later).** Turn it on in setup or Settings › iCloud Sync on each Mac to keep notes, summaries, recording audio, and each note's matched calendar event (including attendee names and emails) the same on your Macs signed in to the same iCloud account. A recording downloads to another Mac when you play, retranscribe, or save it there. Notes are stored in your own private iCloud database; Quill has no server. **Turn Off and Delete from iCloud** removes what Quill stored there (audio it can't delete right away is retried at the next launch, or, for another iCloud account, when you sign in to it again) and turns sync off on every Mac. Notes already on each Mac stay, but a recording a Mac never downloaded can't be downloaded afterward.
- **Connections and Sync step in setup.** New installs choose iCloud sync and AI tools during setup; existing users see a one-time **New settings** window after updating.
- **AI Tools settings tab.** The local MCP server for Claude Code and other AI tools now has its own switch and connection instructions.
- **Apple Calendar** can be connected alongside Google Calendar. macOS asks for calendar access when you connect it; if you choose Don't Allow, use **Ask Again** next to Apple Calendar in Settings to be asked once more, or to open System Settings if macOS can't ask again.
- **Recently Deleted:** deleted notes stay in Settings › Recovery for 30 days.
- Choose a calendar event when importing audio.

### Changed

- **The MCP server is off until you allow it.** Earlier versions always ran it. While it is on, any app on this Mac can connect and read your notes. If you use Claude Code with Quill, turn on **Settings › AI Tools › Allow AI tools like Claude Code to connect to Quill**; a Claude Code session that was already open may need `/mcp` to reconnect.
- **MCP tools renamed.** `list_transcripts`, `get_transcript`, and `get_meeting_source` are replaced by `list_notes` (titles as Quill shows them, with `query`, `since`, `until`, `limit`, and `offset`) and `get_note` (one note with its transcript and original transcript, summary, matched calendar event, audio location, and the context summary, which can mention window titles or selected text). The old names now return an error, so update any prompts or scripts that call them.
- The matched calendar event (title, times, and attendees) is no longer sent to a cloud AI provider when making a meeting summary. Summaries made on your Mac with a local model still use it.
- The Note Browser is always on: Quill keeps its Dock icon and opens the Note Browser at launch, even if you had turned it off. Its Settings switch is gone.
- Setup resumes where it stopped after macOS restarts Quill for Screen Recording permission.

### Fixed

- Shortcut pickers show the selected shortcut, including Tap to Toggle's Fn + Command default.
- Deleting all of an edited transcript's text now clears the original too, instead of bringing the original back on reopen.
- An open note follows title changes made elsewhere, and the transcript editor stays when its text is cleared.
- Note Browser headers sit below the title bar on macOS versions with a taller title bar.
- The Settings window has a minimum size.
- Google Calendar shows offline calmly and no longer flashes errors for cancelled refreshes.
- Local AI requests already waiting finish before switching models.

## [1.0.0] - 2026-10-07

### Changed

- Quill is now signed with an Apple Developer ID and notarized by Apple. New downloads open without the "Open Anyway" step in Privacy & Security.
- Because the app's signature changed, macOS asks again for the permissions Quill uses after this update. If dictation shortcuts, pasting, screen context, or Apple Live transcription stop working, open **System Settings → Privacy & Security** and turn Quill back on under **Accessibility**, **Screen Recording**, **Microphone**, and **Speech Recognition**. This happens only once.
- If macOS asks whether Quill may use your keychain, choose **Always Allow** so Google Calendar stays connected. If calendar reminders or meeting titles stop, sign in to Google Calendar again in Settings.
- If you use Quill 0.1.5 or earlier, its built-in updater cannot install this version. Download [Quill.dmg](https://github.com/woosublee/quill/releases/latest/download/Quill.dmg) and replace the app once; later updates arrive automatically.

## [0.6.0] - 2026-10-02

### Added

- You can now edit a meeting summary directly, the same way you edit a transcript. Click any line to change it, press Return to add a line below, and on macOS 14 and later press Delete on an empty line to remove it. Every section can be edited, including the owner and due date of action items, and new action items get their own checkbox. Changes save on their own.
- An edited summary shows "Edited summary" with Revert to Original, which brings back the summary Quill made while keeping completed action items checked.
- Regenerating a summary or retranscribing a note in the Note Browser no longer replaces what you have right away. The new version appears next to the current one, and nothing changes until you choose Keep Current or Use New. A retranscribed transcript is copied to the clipboard only when you choose to use it.

### Improved

- The note toolbar now follows the open tab. Retranscribe sits on the Transcript tab, Regenerate Summary on the Summary tab, and both are in the same place.
- When a summary is being made or a note is being retranscribed while you are on the other tab, the tab shows a spinner, then a dot when a new version is ready to choose.
- Making a summary now shows the same progress indicator as retranscribing, and notices on the Transcript tab stay visible while it retranscribes.

### Fixed

- After retranscribing a note, Settings › History now shows the new transcript instead of the old one.

## [0.5.3] - 2026-10-02

### Fixed

- A note recovered from earlier history in Recovery settings while it was cloud-transcribing now shows that the transcription stopped, with Retry transcription, instead of an endless "Resuming cloud transcription...".
- After you delete a note or summary, the bar on Cancel now matches the time left even if the Mac sleeps during those few seconds.
- The search field now stays open and keeps focus when a new note appears or the open note is deleted while you search.

## [0.5.2] - 2026-10-01

### Improved

- On macOS 26 and later, Apple Speech uses Apple's newer on-device speech model when it's available for your language. The first time you use a language, macOS downloads the model in the background, and Quill keeps using the previous model until the download finishes. Your audio and transcripts still stay on this Mac.

### Fixed

- Apple Speech dictation no longer drops what you said before a pause.

## [0.5.1] - 2026-09-30

### Improved

- Scrolled content now fades out at the top of Settings pages and under a note's header, instead of running into the window edge or being cut off.
- The Settings sidebar now starts closer to the window buttons.

## [0.5.0] - 2026-09-30

### Added

- Added Cancel after deleting notes. The confirmation stays, and for about five seconds after you delete one or several notes, a notice at the bottom of the note list offers Cancel, with a fill in the button showing the time left. Deleting only a meeting summary can be cancelled the same way. Notes that are still recording or transcribing can't be deleted until that work finishes.
- Custom vocabulary can now teach specific mishearings with an arrow, such as `cloud code -> Claude Code`, and several heard forms can share one correction with `|`. Corrections apply when dictation cleanup is on. Plain entries work as before.
- Note Browser search now finds words in saved meeting summaries. A note that matches only in its summary opens on the Summary tab.
- Quill now tells you while recording when the microphone picks up no sound at the start of a recording, or when its input stops. Recording keeps going.
- Recordings that automatic recovery couldn't restore now stay in the list and explain what happened, with Recover Again and Open Folder when recording pieces remain. Deleting such a note also removes its pieces, and it doesn't come back.

### Changed

- Apple Speech now always transcribes on this Mac, for live and file transcription. Languages that can't be transcribed on this Mac now show a message suggesting another model, instead of using Apple's servers.

### Improved

- The open note now follows the search: if it isn't a result, the first result opens, and a search with no results says so. Clearing the search returns to the note you were viewing. Notes without a cleaned-up transcript are found by their original transcript.
- A cloud transcription that couldn't resume after Quill restarted now shows as stopped, with Retry transcription, instead of an endless "Resuming cloud transcription...".
- When the cleanup model returns an empty result for a long transcript, Quill asks it once more before giving up.

### Removed

- Removed Obsidian export and its Gemini CLI processing, including the ⋯ button in the note toolbar.

### Fixed

- Fixed the Note Browser search field disappearing when a search had no results.

## [0.4.2] - 2026-09-28

### Fixed

- Fixed automatic updates getting stuck on "Preparing update..." when Quill downloads an update in the background. Settings now says the update is ready to install, and Settings and the menu bar offer Restart to Update. The update still installs when you quit Quill. Updating to this version may still need Check for Updates or quitting Quill once.

### Improved

- Removed the technical note about how updates are delivered from the Updates settings.

## [0.4.1] - 2026-09-28

### Improved

- Kept a note's own name in the note list while it is transcribed again, instead of showing "Transcribing..." or "Post-processing...". Imported files transcribed by a cloud model are shown as "Imported Audio" while they transcribe, instead of "New Recording".
- Gave the Settings window the same clean title bar as the Note Browser, with no title text or separator line.
- Made double-clicking the top of the Note Browser and Settings follow your macOS setting for double-clicking a window's title bar (zoom, minimize, or do nothing).
- Made Tab move to the next field from a note's title instead of typing a tab.
- Made the note list usable from the keyboard: Tab reaches it, and ↑/↓ open the note above or below.
- Improved VoiceOver across the app:
  - Note list rows read the name, date, and status.
  - The note detail's audio player, title, and transcript are labeled, and ←/→ move playback by 5 seconds.
  - Copy announces "Copied", and summary sections are headings.
  - The recording overlay labels its Stop button and announces transcribing, done, failures, and full error messages.
  - Meeting reminders are announced, with Start and Close available.
  - Setup and the permission guide can be used with VoiceOver and the keyboard.
  - Settings reports the selected tab and options.
  - The menu bar icon reads Quill's current state.
- Followed macOS accessibility display settings: Reduce Motion stops looping animations, Increase Contrast strengthens faint text and lines, Differentiate Without Color marks failed notes with a symbol, and Reduce Transparency makes the Note Browser's translucent bars solid.

## [0.4.0] - 2026-09-27

### Added

- Added Retry Post-processing for notes whose post-processing failed. It cleans up the stored transcript again without transcribing the recording again, and explains when it can't run, such as when post-processing is off.
- Showed a new note in the Note Browser as soon as recording starts, for every transcription method. The list shows the running recording time, and the same note becomes the transcript when you stop.
- Asked which model to use when you transcribe or retry a note while transcription is off, or when the selected model can't transcribe files. The model you pick is used for that note only.

### Improved

- Redesigned the Note Browser header: the window controls share the sidebar's first row, and the audio source and transcription model for the next recording sit right below. Search opens from the magnifier or ⌘F and closes with Esc; while searching or selecting, it takes the place of that row. Recording starts from a round red button at the bottom of the list, which turns into a Stop button while recording.
- Showed a loading layer over a note while it is transcribed again, without the note blinking.
- Made issue messages calmer and more consistent. Warnings above a transcript or summary take one line, with details behind an ⓘ button and a close button. Failed and recovered notes show a simple centered message with one action.
- Showed "Nothing to clean up" as a quiet note instead of a warning when post-processing has nothing to change.
- Kept a failed note's name in the list, with a short "Couldn't transcribe" preview.
- Grouped the Summary tab's notices into one line with a "+N" button, and moved Delete Summary into the toolbar trash, which asks whether to delete only the summary or the whole note.
- Listed transcription choices by model name and marked the ones that transcribe live.
- Showed the Note Browser's empty state once instead of twice.
- Made the audio source and model buttons open from anywhere on the button, from the keyboard, and with VoiceOver.
- Stopped highlighting a button when the Note Browser opens.

### Fixed

- Removed subtitle-style dialogue dashes from Native Whisper transcripts.
- Fixed the note title being clipped under the title bar, and the note toolbar showing a text cursor instead of an arrow.

## [0.3.0] - 2026-09-27

### Added

- Added Qwen3-ASR 0.6B as an on-device transcription model. It is transcription only, downloads about 1 GB, runs on Macs with 8 GB of memory, leaves silence empty instead of inventing text, and follows the transcription language you choose for the major languages it supports.
- Guided Screen & System Audio Recording and Accessibility permissions with a small panel next to System Settings: drag Quill's icon into the list and turn it on. Quill no longer opens a system permission dialog and System Settings at the same time, and the panel closes once access is granted. Starting a system audio recording without that access now opens the same guide instead of recording.

### Fixed

- Fixed Native Whisper failing an entire transcription when its output contained one broken character; the transcript is now kept without that character.

## [0.2.0] - 2026-09-26

### Added

- Added Gemma 4 E4B as a second on-device model next to Qwen2.5 7B. One download (about 6 GB) makes it available for post-processing, meeting summaries, screen Context, and transcription. Screen Context runs on this Mac, screenshots included. Gemma 4 E4B needs a Mac with at least 16 GB of memory.
- Transcribed on this Mac with Gemma 4 E4B, the same way as Native Whisper: in Settings, the Note Browser, audio import, retranscription, and onboarding. Long recordings are split at pauses into short parts, and a recording interrupted by a quit or crash resumes transcription from where it stopped.

### Improved

- Showed the transcription model's name in the Note Browser, such as "Gemma 4 E4B" or "Whisper Large v3 Turbo", instead of only the method.
- Added a Settings hint when transcription uses an on-device AI model and another feature uses a different one, since each recording then reloads a model.
- Retried a failed on-device screen Context request with text only, as Cloud already does.
- Kept your chosen on-device model when it is partly downloaded or damaged; the feature stays off until the model is ready instead of switching to another model.

## [0.1.45] - 2026-09-26

### Fixed

- Fixed Local AI and Native Whisper failing to start on macOS 13–15. Their bundled helpers had required a newer macOS than the app supports.
- Fixed Local AI failing on its first use after an update while the new runtime prepared itself; Quill now waits for it instead of keeping the raw transcript.
- Reported Local AI startup failures right away when the on-device runtime exits during launch, instead of after a long wait.

### Improved

- Updated the on-device AI runtime, preparing for additional local models.
- Used processor-specific acceleration in the Local AI and Native Whisper helpers on both Apple Silicon and Intel Macs, and limited Local AI memory use.

## [0.1.44] - 2026-09-26

### Added

- Selected and deleted several notes at once in the Note Browser with the Select button, the right-click menu, or ⌘-click, ⇧-click, and ⌘A. Notes that are still recording or processing are left out of the selection.

### Improved

- Continued Apple Live transcription after switching the audio source mid-recording, and kept every segment in the final note instead of transcribing the whole recording again.
- Showed "Post-processing..." separately from "Transcribing..." in the Note Browser list and menu bar, and displayed these list labels in the app language.

### Fixed

- Fixed the audio-source menu feeling sluggish during Apple Live recording.

## [0.1.43] - 2026-09-18

### Fixed

- Allowed Record-only setup with System Audio without requesting unnecessary microphone access, while still requiring Screen & System Audio Recording permission.
- Added an explicit recording-source choice during Record-only setup, preserved the choice when navigating back, and rechecked required permissions before saving the source and completing setup.

## [0.1.42] - 2026-09-15

### Improved

- Extended Save Files to export saved Meeting Summaries as separate TXT or Markdown files, including notes that only have a saved summary.
- Kept the Save Files layout stable as export selections change and showed when a saved summary may be out of date.

### Fixed

- Added filename-length preflight before exports, including generated summary suffixes, to reduce partial writes caused by overlong filenames.
- Distinguished interrupted transcription-service connections from offline errors, with clearer retry and alternative-network guidance in English and Korean.

## [0.1.41] - 2026-08-26

### Improved

- Continued `System Default + System Audio` recordings with the available source when one recorder fails to start after the required permissions are granted, while showing a persistent notice that identifies the missing and active inputs.
- Opened the Note Browser and started MCP integrations immediately after first-run setup, matching the normal relaunch path without starting services twice.
- Hardened transcript response handling so malformed JSON-like outputs and empty JSON containers are rejected while valid plain-text and one-word dictation remain accepted.

### Fixed

- Preserved Meeting Summary data, Calendar matches, language, processing status, titles, and other note metadata when transcripts are edited.
- Prevented failed Context captures from entering post-processing or Meeting Summary prompts, and classified unusable provider responses accurately.
- Prevented Realtime transcription from waiting indefinitely for a final commit by falling back to durable file transcription after a 10-second timeout.
- Classified oversized transcript-cleanup requests accurately, removed recovery actions that no longer apply after cleanup is disabled, and hid Calendar title suggestions that would not change the note title.

## [0.1.40] - 2026-08-16

### Improved

- Simplified the selected-note metadata header by keeping the compact `CTX` indicator without displaying generated Context summary prose.
- Hardened internal ownership and lifecycle boundaries for note storage, history recovery, Meeting Summary generation, transcription retry and resume, and local model management while preserving existing user-facing behavior.

## [0.1.39] - 2026-08-11

### Improved

- Show localized weekdays beside recording timestamps in the Note Browser list and note details, including recordings that span midnight.

## [0.1.38] - 2026-08-10

### Improved

- Adapted transcript cleanup automatically for short dictation and long meeting transcripts while preserving the source structure, language, and mixed-language text.

### Fixed

- Kept the original transcript when automatic-language cleanup translates all or part of a reliably detected source-language chunk, including Local AI processing.
- Preserved commands, paths, identifiers, URLs, email addresses, dates, and numeric facts when cleanup output is validated.

## [0.1.37] - 2026-08-06

### Fixed

- Rejected complete, partial, or reformatted transcript-cleanup prompt echoes and kept the original transcript instead of saving an incomplete model response.

## [0.1.36] - 2026-08-06

### Improved

- Made transcript cleanup warnings explain the safe, specific cause—including model output, response, context-limit, request, and timeout failures—and expose the selected model and effective timeout in Details.

### Fixed

- Kept dismissed cleanup warnings hidden during retranscription, including resumed Cloud retries, and showed a new warning only after its retry result was saved.
- Preserved original transcript fallbacks while correctly classifying malformed cleanup responses, empty model results, provider context limits, HTTP timeouts, and fractional timeout overrides.

## [0.1.35] - 2026-08-05

### Improved

- Extended Local AI post-processing time for cold model startup while keeping Cloud requests responsive.
- Added clearer timeout guidance for transcript cleanup and selected-text edits.

### Fixed

- Preserved original transcripts when AI cleanup times out and recorded accurate processing outcomes across audio imports, retries, and interrupted Cloud transcription resumes.

## [0.1.34] - 2026-08-02

### Improved

- Reduced typing lag in Vocabulary and Prompt editors by saving drafts on focus changes while flushing active drafts before recording snapshots them.
- Updated curated Cloud model choices, including currently supported Groq models and clearer image-input guidance for Context.

### Fixed

- Preserved custom prompt modification dates when draft flushes or prompt tests do not change the trimmed prompt.

## [0.1.33] - 2026-08-02

### Added

- Added a protected recovery flow for unavailable recording history: archive the current generation, start fresh, inspect and import snapshots from Recovery settings, and automatically delete completed recovery snapshots after seven days.

### Improved

- Protected recording history and audio assets when loading or persistence fails, blocking unsafe mutations while providing clear recovery guidance.
- Preserved spoken-language context through transcription and retries, with safer meeting-summary validation, durable diagnostics, consistent retry and deletion controls, and warnings when summary evidence cannot be verified.

### Fixed

- Untitled note exports now use locale-aware recording timestamps for filenames while continuing to prefer custom and calendar titles.

## [0.1.32] - 2026-07-31

### Improved

- Hardened Local AI processing with a 16 GiB model gate, completion-readiness retries, safer summary evidence validation, and durable recording-recovery storage checks.
- Retired the unsupported Qwen2.5 1.5B Local AI option while preserving unavailable saved selections for explicit replacement.

## [0.1.31] - 2026-07-30

### Added

- Added independent microphone selection for Microphone and Microphone + System Audio recording, so a chosen microphone stays in use when recording alongside System Audio.

### Improved

- Microphone selectors now show the active macOS default input device alongside System Default, and update when the default input changes without delaying menus.

## [0.1.30] - 2026-07-27

### Fixed

- Restored timestamp-based decoding in Native Whisper so local transcription follows detected speech boundaries instead of advancing in fixed 30-second windows.
- Made Native Whisper's Auto Detect option explicitly request automatic language detection instead of falling back to English.

## [0.1.29] - 2026-07-27

### Fixed

- Kept a discovered update visible in Settings and the menu bar after Quill restarts, while clearing notices for installed, skipped, or no-longer-available updates.
- Corrected the Sparkle setting used for the scheduled update-check interval.

### Improved

- Hardened official release publishing so stable display versions and build numbers must both move forward, with verification of the published latest appcast and Sparkle signature metadata.

## [0.1.28] - 2026-07-25

### Added

- Added in-app meeting summaries for completed notes, using the configured AI processing backend with retry and output-language controls.

### Improved

- Moved System Prompt, Instruction Guard, and Context Prompt editing and testing into a dedicated Prompts settings screen, keeping Models focused on providers, models, and context input settings.

## [0.1.27] - 2026-07-24

### Improved

- Kept Note Browser transcription choices and Models settings aligned, so the selected processing backend and model remain consistent across recording, import, retry, and configuration flows.
- Made context capture more resilient: Quill now warns when immediate capture is unavailable and only includes retry context when the active context setting permits it.

### Fixed

- Moved live-transcriber teardown off the main thread when switching inputs, reducing UI stalls during an active recording setup change.
- Scoped dismissible warning banners to their originating warning so one dismissal does not hide unrelated recovery guidance.

## [0.1.26] - 2026-07-22

### Added

- Added a retranscription recovery flow to Note Browser: saved recordings keep a visible retry entry point even when the currently selected transcription backend can't retry, with clear guidance to set up or switch to a supported model.
- Added a generic file export flow to Note Browser: save transcript text (as `.txt` or `.md`) and the original recording audio to any folder, remembering the last destination and confirming before replacing existing files.
- Enabled Note Browser by default for new installs.

### Improved

- Rebuilt onboarding as a streamlined 5-step wizard (Welcome, Processing, Permissions, Shortcut, Ready), running Native Whisper installs in the background instead of blocking setup navigation.
- Kept the existing Obsidian and Gemini export flow available from Note Browser's more-actions menu alongside the new file export.

## [0.1.25] - 2026-07-21

### Added

- Added durable recording journals and startup recovery for microphone, system-audio, and combined recordings, including sessions that switch audio inputs or encounter storage failures.
- Added automatic chunking, retry/backoff, and durable resume for oversized or interrupted cloud transcriptions.

### Improved

- Streamed combined-audio mixdown with bounded memory so long recordings no longer require loading entire source files at once.
- Built the bundled Native Whisper helper with an explicit embedded Metal contract on Apple Silicon.
- Replaced raw transcription and post-processing errors with safe, localized guidance and contextual recovery actions across Note Browser, Setup, Settings, and recording surfaces.

### Fixed

- Preserved recoverable audio and history state across crashes, force-quits, interrupted input switches, and low-storage failures.
- Kept original transcripts available when post-processing fails while presenting the failure as a warning instead of marking the note as failed.

## [0.1.24] - 2026-07-18

### Improved

- Redesigned Models settings around Cloud Provider, Transcription, Post-processing, and Context, with clearer model selection, API-key readiness, and feature-specific details.
- Integrated Native Whisper download and deletion controls with the main transcription model selector while preserving active-model behavior during installation.
- Kept installed legacy mlx-whisper choices available independently from the advanced management toggle.

### Fixed

- Preserved the selected Standard, Realtime, or Local transcription choice when saving a Cloud API key.
- Restored Native Whisper management immediately when opening Settings, removed a model-status refresh that could briefly freeze the UI, and added confirmation before closing Settings during a download.
- Disabled Output Language only when both Post-processing and Edit Mode are off, with localized guidance.

## [0.1.23] - 2026-07-17

### Added

- Added English and Korean app localization, including localized setup, settings, recording, meeting reminder, transcription, and update experiences with locale-aware formatting and automated resource validation.

### Fixed

- Fixed a startup crash when a stored Apple Live transcription choice for `System Default + System Audio` fell back to an installed Native Whisper model.

## [0.1.22] - 2026-07-17

### Security

- Restricted the local MCP server to loopback connections, validated local `Host` values, rejected browser-origin requests, and removed wildcard CORS access. Existing Claude Code MCP setups continue to use `http://localhost:3457` without an API key or migration.

### Improved

- Post-processing now switches to the fallback model immediately when the primary model is rate-limited and uses the updated Qwen 3.6 defaults for fallback and context work.
- Preserve exact wording translation now safely retains the literal transcript when a translation provider returns an empty result.
- Added English and Korean README documentation with clearer first-launch guidance.

## [0.1.21] - 2026-07-07

### Improved

- The Note Browser transcription selector now shows compact backend names in the sidebar while preserving the full backend/model description for assistive technology.

## [0.1.20] - 2026-07-07

### Improved

- The Note Browser transcription menu now shows the selected backend and model, distinguishing API Standard, API Realtime, Native Whisper, Apple Live, and installed legacy mlx-whisper models.
- Audio import now uses the same backend/model choices as the Note Browser, so choosing Native Whisper or a legacy mlx-whisper model matches the backend used for the import job.

## [0.1.19] - 2026-07-07

### Improved

- Long Note Browser detail titles now stay on one line while allowing horizontal scrolling to reveal hidden text.
- The legacy mlx-whisper settings toggle now keeps legacy model choices visible without forcing the legacy engine, so switching to another local model no longer hides those choices.

## [0.1.18] - 2026-07-06

### Improved

- Native Local Whisper now supports compatible audio imports by preparing selected files for the bundled whisper.cpp runtime.
- Audio import keeps API-compatible formats selectable while only offering Local Whisper for formats the native runtime can handle.
- Local Whisper imports now fail faster when the bundled runner or model is unavailable, before converting audio.
- The global API key field in Settings can now be cleared after a key has been saved.

## [0.1.17] - 2026-07-06

### Added

- Local Whisper beta now ships with a bundled native whisper.cpp runtime and managed recommended model download, so Quill recordings can use local transcription without developer-installed Python, pipx, mlx-whisper, Hugging Face CLI, or ffmpeg.

### Improved

- The Local/API transcription settings tabs no longer switch Note Browser into an unavailable API mode when no API key is configured.
- Native Local Whisper model installs now verify file size and checksum, clean up partial downloads more safely, and keep download cancellation accessible from the keyboard.

## [0.1.16] - 2026-06-30

### Improved

- Note Browser audio player labels now keep their full intrinsic width, so long durations no longer overlap the waveform.
- Waveform bars now clamp spacing to stay inside the available player width, including narrow layouts.
- The Recordings sidebar header stays on one line while recording or when the count grows.
- The Note Browser detail toolbar restores the Liquid Glass pill on macOS 26 and keeps an ultra-thin material fallback on older macOS versions.

## [0.1.15] - 2026-06-27

### Improved

- Imported audio transcription now uses one consistent configuration snapshot for local/API transcription, language, vocabulary, and post-processing settings, reducing mismatches between the import dialog and background jobs.
- Imported audio files are copied off the main thread before transcription starts, keeping the app more responsive when selecting larger files.
- Instruction Guard now remains active when Quill translates dictated output, so translation runs still avoid answering or executing dictated instructions.

## [0.1.14] - 2026-06-25

### Added

- Paste custom words into your vocabulary straight from the menu bar, with a brief checkmark confirmation.
- New setting to keep dictations in your clipboard history (off by default), so clipboard managers like Paste, Raycast, or Maccy can record them when you want.
- Instruction Guard: when post-processing looks like it answered your dictated text instead of cleaning it up, Quill retries or falls back to the literal transcript. It can be toggled off in settings.

### Improved

- Transcription errors now tell a real network outage ("No internet — check connection") apart from a slow-provider timeout, instead of showing a confusing system message.

### Fixed

- Fixed a recording overlay window leak that kept the app busy in the background (CPU and memory) after dictations.

## [0.1.13] - 2026-06-19

### Fixed

- Google Calendar sign-in is now available again in released builds. The 0.1.12 build shipped without its bundled Google OAuth credentials, so calendar sign-in reported "not configured"; release builds now embed the credentials again.

## [0.1.12] - 2026-06-19

### Added

- The note audio player now supports pause and resume, seeking by clicking or dragging anywhere on the waveform, and a volume control in the player.

### Improved

- Recording the microphone together with system audio no longer adds crackle. The two sources are now mixed continuously instead of switching gain per sample.
- Quill now checks for updates daily instead of weekly, so released fixes reach you sooner.

## [0.1.11] - 2026-06-17

### Added

- Recording Overlay settings: choose how the overlay shows recording progress — Waveform only (new default), Show elapsed time on hover (the previous behavior), or Show elapsed time instead of the waveform. Clicking the overlay still opens the input switcher in every mode.

### Improved

- Accessibility is now requested only when a recording will actually use it — auto-paste or command mode. Plain dictation, MCP, Rec-button, and calendar recordings no longer demand Accessibility or block on it. When it is needed, the app shows the single native macOS prompt instead of a custom alert first.

### Fixed

- Switching the audio input mid-recording to a source that lacks permission (e.g. System Audio without Screen Recording) now shows a short notice on the overlay itself, instead of silently doing nothing. The detailed guidance still appears in the menu bar.

## [0.1.10] - 2026-06-17

### Added

- Note Browser: a down-chevron beside the Rec button lets you choose the audio input for the next recording — System Default, System Audio, or System Default + System Audio, plus any connected microphones — with the current input checked.

### Improved

- Recordings that switched inputs mid-session now finish faster: the captured segments are stitched by copying the raw audio instead of re-encoding it sample by sample, removing the pause before transcription on longer recordings.

## [0.1.9] - 2026-06-16

### Added

- Hover the recording overlay's waveform to see the elapsed recording time without taking up extra space — it shows in the same spot as `MM:SS` (or `H:MM:SS` past an hour) and reflects the full session, including across mid-recording input switches. Clicking the waveform still opens the input switcher.

## [0.1.8] - 2026-06-16

### Added

- Switch the audio input while a recording is in progress: click the recording overlay's waveform to choose System Default, System Audio, or System Default + System Audio without ending the session. Audio captured before each switch is stitched into a single continuous note.

### Fixed

- On displays without a notch, the recording overlay no longer extends past the menu bar — its height now matches the menu bar. The meeting reminder overlay uses the same height so it stays aligned when it wraps an active recording.

## [0.1.7] - 2026-06-13

### Improved

- Adopted the upstream permission polling fix so Accessibility and Screen Recording polling stops once both permissions are granted.
- Re-checks Accessibility trust immediately before recording starts to avoid stale permission state.

## [0.1.6] - 2026-06-13

### Added

- Replaced the custom in-app updater with Sparkle 2, including Sparkle-signed appcast generation for future updates.

### Improved

- Kept the stable `Quill.dmg` release asset as the bridge path for existing installs using the previous updater.
- Separated manual ad-hoc release artifacts from the stable update channel.

## [0.1.5] - 2026-06-05

### Added

- Model picker dropdowns in Settings for the post-processing, fallback, context, and transcription models, including qwen3-32b and a Custom entry for any other model ID.

### Improved

- Post-processing handles reasoning-model output more cleanly, stripping `<think>` tags and normalizing providerless model aliases.

### Fixed

- Transcription no longer hangs indefinitely when a provider accepts the connection but never returns a response.

## [0.1.4] - 2026-05-31

### Improved

- Adopted upstream overlay improvements, including multi-display overlay selection, in-pill error notifications, retry-to-clipboard behavior, and configurable local model timeout settings.
- Unified transcript post-processing so app context, API transport, and transcription flows use the same shared path.

### Fixed

- Fixed recording overlay target screen resolution by bridging the AppKit screen number through `NSNumber` before converting to a display ID.
- Preserved Paste Again behavior when post-processing fails by keeping the completed transcript available earlier in the flow.
- Avoided false screen recording alerts in upstream permission handling.

## [0.1.3] - 2026-05-29

### Improved

- Reorganized Settings into focused sidebar sections (Models, Shortcuts, Input, About) so the General page is no longer overcrowded. General now keeps app, updates, and permissions, and menu-bar shortcut links open the Shortcuts section.
- Run Log is now a developer-only tab, since the Note Browser covers transcript history for everyday use.

### Fixed

- Removed a retired signing certificate from the updater allowlist now that signing is consolidated on a single certificate.

## [0.1.2] - 2026-05-27

### Fixed

- Updated Quill repository, release, updater, and website links to use the renamed `woosublee/quill` repository.
- Reworded the README download link so the link purpose is clear to readers and assistive technology.
- Fixed local release signing by clearing staged app metadata before codesigning.

## [0.1.1] - 2026-05-26

### Fixed

- Fixed in-app updates for the temporary self-signed Quill release channel by allowing known Quill signing certificates after Gatekeeper rejects the DMG, while keeping staged app metadata and code-signing validation before replacement.

## [0.1.0] - 2026-05-17

### Added

- First public Quill release as a maintained fork of `zachlatta/freeflow`.
- Quill branding, bundle identity, app metadata, release packaging, and fork-specific setup flow.
- Local transcription setup path with model download lifecycle improvements and clearer local-only setup messaging.
- Google Calendar connection, calendar-based note title suggestions, meeting recording reminders, sync status, and calendar matching diagnostics.
- In-app meeting reminder overlay for upcoming recordings, with macOS notification fallback.
- Note Browser workflow improvements, including custom note titles, persisted title migration, and clearer recording time display.
- Configurable recording cancel shortcut with conflict validation and settings UI.
- System Audio capture and System default + System Audio recording for meeting audio workflows.
- Quill MCP setup instructions for connecting the running app to Claude Code.

### Improved

- Recording overlay behavior now follows upstream notch-side improvements while preserving Quill-specific layout choices.
- Stopped transcription completion now has a more reliable completion flow.
- Google Calendar sync and error states are clearer in Settings.
- Release metadata is stamped into app bundles so release builds can be traced by version, build number, and release tag.
- Privacy and Google data-sharing disclosures now better match Quill's Calendar integration behavior.

### Fixed

- Fixed cases where the recording overlay could disappear after display changes.
- Fixed local model download cancellation and download progress layout edge cases.
- Fixed duplicate legacy note title migration keys.
- Fixed calendar reconnect prompt paths that could send users through an unnecessary flow.

## Upstream FreeFlow history

The entries below come from the upstream FreeFlow project before this fork started publishing Quill releases.

## [0.3.3] - 2026-04-25

### Added

- Output Language setting for automatically translating dictated text before it is pasted.
- Transcription Language setting for choosing the language FreeFlow listens for during dictation.
- Recording state flag file for external tools that need to know when FreeFlow is actively recording.
- Distinct FreeFlow Dev app and menu bar icons so development builds are easier to tell apart from release builds.

### Improved

- Permission prompts and setup screens now use the correct app name for the installed build.
- Release notes in update prompts now render changelog formatting more clearly.
- Development builds now have clearer bundle naming and icon handling.

### Fixed

- Fixed audio recording crashes caused by unexpected input formats, resampling, and upload-path conversion.
- Fixed cases where FreeFlow could silently fall back when the selected microphone was unavailable.
- Fixed paste shortcuts on Colemak-DH and other non-QWERTY keyboard layouts.
- Fixed output language handling when custom system prompts are enabled.

## [0.3.2] - 2026-04-23

### Fixed

- Removed the pause-based audio interruption mode that could misfire and resume playback unexpectedly; dictation now only mutes audio.

## [0.3.1] - 2026-04-23

### Added

- Faster live dictation with realtime transcription support.
- A setting for choosing the realtime transcription model.
- Run log exports, so you can save a full dictation run for debugging or sharing.
- A Copy Transcript action in the run log.
- A voice command for submitting text: say "press enter" at the end of a dictation.
- Audio controls that can mute or pause other audio while you dictate, then restore it when recording stops.
- Build details in Settings for easier troubleshooting.
- Direct shortcuts from FreeFlow to the right macOS permission settings.
- A What’s New popup when an update is available.

### Improved

- Recording feedback now feels more responsive.
- The run log is easier to scan and use.
- Exported run logs include more useful context for reproducing issues.
- Realtime transcription is more reliable when recordings are cancelled, retried, or finish with no text.
- Provider settings are easier to edit without accidental whitespace or half-saved values.
- FreeFlow now warns you if alert sounds may be hard to hear because system audio is muted or very low.
- Update prompts now show the version, release date, and release notes more clearly.
- FreeFlow now uses proper version numbers for updates instead of internal build names.

### Fixed

- Fixed cases where arrow or navigation keys could be mistaken for Fn shortcut input.
- Fixed a clipboard timing issue that could paste the wrong content.
- Fixed empty realtime transcriptions getting stuck instead of finishing cleanly.
- Fixed waveform glitches caused by invalid audio levels.
- Filtered out more common transcription artifacts.
- Fixed alert sound hints staying visible after alert sounds are turned off.
- Fixed update checks so users only see real app releases, not internal builds.
- Fixed update checks so the app does not offer an older or already-installed version.
