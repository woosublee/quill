<p align="center">
  <img src="Resources/AppIcon-Source.png" width="128" height="128" alt="Quill icon">
</p>

<h1 align="center">Quill</h1>

<p align="center">
  English · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  Speak your thoughts, meeting notes, and edits into any Mac app, then turn them into polished text you can use immediately.
</p>

<p align="center">
  <a href="https://github.com/woosublee/quill/releases/latest/download/Quill.dmg"><b>Download Quill.dmg</b></a><br>
  <sub>Works on all Macs (Apple Silicon + Intel)</sub>
</p>

---

<p align="center">
  <img src="Resources/demo.gif" alt="Quill demo" width="600">
</p>

## What is Quill?

Quill is a free, open-source Mac dictation app for turning spoken ideas into text you can actually use. Instead of stopping to type, you can hold a shortcut, say what you mean, and let Quill transcribe, clean up, and paste the result into the app you are already using.

It is built for everyday writing and work notes: replying to messages, drafting documents, capturing meeting thoughts, rewriting selected text, and keeping a local history of what you dictated. Quill can use app context, custom vocabulary, calendar context, and cleanup prompts so the output reads less like a raw transcript and more like finished writing.

## What Quill helps with

- **Capture thoughts before they disappear:** Speak rough ideas, meeting notes, follow-ups, or drafts without switching away from the app you are using.
- **Record the right audio source:** Choose a microphone independently, then record the microphone, System Audio, or both together—and switch sources mid-recording without ending the session.
- **Write into any Mac app:** Dictate into text fields, documents, chat apps, browsers, terminals, and other focused inputs.
- **Turn speech into finished text:** Clean up filler words, punctuation, phrasing, names, and project-specific vocabulary before the text is pasted.
- **Edit by voice:** Highlight existing text and say what to change, such as “make this shorter” or “turn this into bullets.”
- **Keep context with your notes:** Use local history, optional calendar context, and Note Browser workflows to connect recordings with the work they came from.
- **Start fast with AirPods:** Optionally keep supported AirPods' microphone ready so the first words of a short dictation aren't lost (macOS 26 or later, off by default).
- **Turn meetings into notes:** Summarize a recording into key points and to-dos, and see who said what (macOS 14 or later on Apple silicon).
- **Keep notes on all your devices:** Sync through your own iCloud or Google Drive with your other Macs and with [Quill for iPhone and iPad](https://apps.apple.com/app/id6823384148).
- **Choose your transcription path:** Use provider-based transcription or local transcription options depending on your privacy, speed, and setup needs.
- **Automate with Claude Code:** Expose a local MCP server so Claude Code can start recordings, add context, stop recordings, and find and read your notes.

## How it works

1. Quill records audio when you press your dictation shortcut and shows a compact overlay near the notch with a live waveform (and optional elapsed time).
2. It transcribes the audio using your configured local or provider-based transcription option.
3. It can clean up the transcript with app context, custom vocabulary, and output preferences.
4. It pastes the final text into the focused app and keeps a local history entry for review or retry.

## Choosing a local transcription model

| Model | Best for | Size | Korean errors | English errors | 30-min recording |
|---|---|---|---|---|---|
| Whisper large-v3-turbo | Recordings in one language | 1.6 GB | 1.5% | 5.3% | 38 s |
| Cohere Transcribe 2 Nano | Everyday recordings (Apple silicon, 8 GB of memory or more) | 0.5 GB | 1.5% | 5.0% | 20 s |
| Qwen3-ASR 1.7B | Meetings that mix Korean and English (16 GB of memory or more) | 2.5 GB | 1.3% | 4.5% | 66 s |
| Qwen3-ASR 0.6B | Languages Nano leaves out, such as Russian or Thai | 1.0 GB | 2.7% | 5.5% | 35 s |
| Gemma 4 E4B | When you already use it for other AI features (16 GB of memory or more) | 6.0 GB | 3.1% | 9.0% | 111 s |

<sub>December 2026, M4 Max, Quill 1.6.3 (Nano: January 2027, on the newer engine it needs). Error rates on FLEURS public read speech (character error rate for Korean, word error rate for English); times on a ~30-minute Korean recording of joined Zeroth read sentences. Real meetings can have more errors.</sub>

## Requirements

- macOS 13 or later.
- Apple Silicon or Intel Mac.
- macOS Accessibility and Microphone permissions.
- A local transcription option or a configured transcription provider/API endpoint.
- Optional: access to the calendars on your Mac or to Google Calendar, for meeting-aware note titles and recording reminders.
- Optional: macOS 14 or later for iCloud sync.

## Quick Start

1. [Download Quill.dmg](https://github.com/woosublee/quill/releases/latest/download/Quill.dmg).
2. Open Quill and complete the setup prompts.
3. Grant the required macOS permissions for dictation and paste automation.
4. Configure a transcription provider, local transcription option, or OpenAI-compatible API endpoint in Settings.
5. Hold `Fn` to talk, or tap `Command-Fn` to start and stop dictation.

## Claude Code MCP Setup

Quill can expose a local MCP server while the app is running, so Claude Code can start recordings, add context, stop recordings, and find and read notes (titles, transcripts, summaries, and calendar events) from your local Quill history.

The server is off until you turn on **Settings › AI Tools › Allow AI tools like Claude Code to connect to Quill**. A connected tool can start and stop recordings, add notes to a recording, receive each new transcript as soon as it is ready, and read your notes and dictations: titles, transcripts (original and edited), speaker names, summaries, recording times, a summary of the app and screen context Quill noted while recording (it can mention window titles or selected text), audio file locations, and matched calendar events (title, times, and each attendee's name, email, response, and whether they're optional or you). While the switch is on, any app on your Mac can connect. Quill doesn't train AI on this data; once a tool has it, its provider's terms decide whether it keeps the data or trains on it, so check your AI tool's data settings. Turning the switch off closes the port and disconnects connected tools.

The local MCP endpoint is:

```text
http://localhost:3457
```

To register Quill in Claude Code, run:

```bash
claude mcp add -s user -t http quill http://localhost:3457
```

Then:

1. Install and launch Quill.
2. Complete the app setup if prompted.
3. Turn on **Settings › AI Tools › Allow AI tools like Claude Code to connect to Quill**.
4. Keep Quill running while using the MCP server.
5. Ask Claude to use the `quill` MCP server. A Claude Code session that was already open may need `/mcp` to reconnect.

Available MCP tools:

- `start_recording` — start a Quill recording session, optionally with initial context such as meeting name, participants, topic, or a Notion URL.
- `add_context` — append more context while a recording is in progress.
- `stop_recording` — stop the recording and trigger transcription.
- `get_status` — check whether Quill is idle, recording, or transcribing.
- `list_notes` — list notes in the Note Browser's order (newest first) as JSON (id, title: the note's own or applied calendar title, else the transcript's first line, recording time, matched calendar event title, whether a summary exists, and a short preview). Filter with `query` (searched like Quill's note search: title, transcript, summary, calendar event title) and `since`/`until` (a `YYYY-MM-DD` day or an ISO 8601 date-time, local time without an offset); use `offset` for the next page when `has_more` is true.
- `get_note` — fetch one note by id as JSON: title and where it comes from (`custom` set by you, `calendar` event title, or `automatic`), ISO 8601 timestamps, matched calendar event and attendees, audio file path (and whether it is on this Mac or only in iCloud or Google Drive), summary (Markdown, marked stale when the transcript changed after it was made), transcript, original transcript, speakers' names and turns, and app context.

Notes:

- Quill MCP does not require a separate MCP API key.
- The server is local to your Mac and is only available while Quill is running.
- The Claude Code registration is user-scoped.
- Each person should run Quill on their own machine and register their own local `quill` MCP server.

## Privacy

Quill does not operate a server that stores your transcripts, audio recordings, calendar data, OAuth tokens, or app history. App data is stored locally on your Mac unless you choose to send data to a configured transcription or AI provider, turn on sync, or allow an AI tool to connect to Quill's local MCP server.

Sync is off until you turn it on, and then you choose one place: iCloud or Google Drive. Quill keeps each finished history entry there, meeting notes and dictations alike, so they match on your devices that sync with the same account.

- **iCloud:** your own private iCloud database (CloudKit). Apple stores the data under your iCloud account.
- **Google Drive:** a folder in your Google Drive that only Quill can open and that doesn't show in Drive. Quill asks only for that folder and doesn't read your other Drive files. Google stores the data under your Google account.

Either way, Quill has no server and cannot read it. A synced entry includes its title, transcripts, meeting summary, speaker labels and names, recording audio, recording times, languages, processing details (models used, file names), and its matched calendar event (title, times, calendar and event IDs, which can be email addresses, your calendar account's email, and each attendee's name, email, response, and whether they're optional or you), including events from Google Calendar. Screenshots, app and window context, selected text, prompts, AI instructions, and custom vocabulary stay on your Mac. **Turn Off Sync** keeps notes in iCloud or Google Drive for your other devices. **Turn Off and Delete from iCloud** (or **from Google Drive**) deletes Quill's data there while each device keeps its notes; if audio can't be deleted right away, Settings says so and Quill retries at each launch.

If Quill closes unexpectedly during a recording, recoverable audio may remain in local application storage. Recovered or partial recordings remain local until you retry transcription or delete them. Startup recovery does not automatically transcribe or upload recovered audio. If you choose **Retry Transcription**, Quill uses the local or provider-based transcription path you selected in Settings.

Calendars are optional, and Quill only reads them: the ones on your Mac if you allow Calendar access, and Google Calendar if you connect it, with read-only access. Quill uses selected calendar events for note title suggestions, recording reminders, keeping the matched event with the note, and meeting summaries generated on your Mac with a local model; a summary generated by a cloud AI provider gets the transcript, with speaker names if the note has them, and no calendar event. Matched events also go to your own iCloud or Google Drive when you turn on sync, and to an AI tool you connect when you allow the local MCP server (see above).

## Credits

Quill is maintained as a fork of [`zachlatta/freeflow`](https://github.com/zachlatta/freeflow) and builds on the original FreeFlow project and its upstream contributors.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to set up the project, build, test, and submit changes.

## License

Licensed under the MIT license.
