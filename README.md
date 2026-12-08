# earshot

A macOS menu-bar app that records a call as two tracks — your microphone and the call app's audio — then
transcribes it, names the speakers, writes a cleaned transcript and a summary (in Ukrainian), renders PDFs, and
(optionally) sends them to Telegram. Meetings are grouped by project.

- **App** (`app/`): Swift 6 / SwiftUI, Core Audio process taps (macOS 14.4+). Detects calls, records, manages
  projects, lets you name speakers, runs the pipeline.
- **Pipeline** (`pipeline/`): Python CLI `earshot-process`, run with `uv`. Owns everything after the recording.
  The app and the pipeline talk only through JSON files in the meeting folder.

## Install (teammates)

1. Prerequisites: `brew install uv ffmpeg` and Google Chrome (used to render PDFs).
   Optional: [Claude Code](https://claude.com/claude-code) (`claude`) to write summaries on your subscription.
2. Copy `earshot.app` to `/Applications`, then remove the quarantine flag (the app is not notarized):
   ```bash
   xattr -dr com.apple.quarantine /Applications/earshot.app
   ```
   (or right-click → Open the first time). Repeat after every update.
3. Launch it. A waveform icon appears in the menu bar; there is no Dock icon.
4. **Налаштування → Ключі**: paste your OpenAI API key (required, for transcription). Paste an Anthropic API key
   only if you pick «Anthropic API» as the summary model. Keys live in the macOS Keychain.
5. **Налаштування → Загальне**: your name (as it appears in transcripts), the meetings folder (`~/Meetings`),
   the summary model (Автоматично / Claude CLI / Anthropic API / OpenAI), «Запускати при вході».

### Permissions

On the first recording macOS asks for:
- **Microphone** — your side of the call.
- **System Audio Recording Only** — the call app's sound (Core Audio process tap; no virtual driver needed).

Both live in System Settings → Privacy & Security. After an update of an unnotarized build macOS may ask again.

## Use

- **A call starts** (Zoom, Chrome, Arc, Telegram, Slack, Teams, FaceTime start using the mic): a «Записати?» panel
  appears with the project preselected. «Записати» starts recording; «Не зараз» stays quiet until that call ends.
- **Manual**: menu → pick a project → «Почати запис (вся система)» records all system audio.
- **Stop**: «Зупинити», or automatically 60 s after the call app releases the mic.
- **Processing** runs by itself: encode → transcribe → merge → clean → summary → render → telegram. Network errors
  are retried after 1, 5, 15 and 60 min. Progress shows in the menu and in the window.
- **Unknown speakers**: open the meeting → «Учасники», press ▶ to hear a phrase, pick a person and a role,
  «Зберегти і перегенерувати». New people join the project roster, so the next meeting names them.

No headphones? The mic also hears the other side. The pipeline drops mic phrases that overlap the call audio by
more than 50 % (voice processing / echo cancellation does not initialise on macOS 26, see the design notes).

**Known limit:** Safari calls are not detected (Safari's audio runs in WebKit helper processes). Use a manual
recording.

## Folder layout

```
~/Meetings/
  <Project>/
    project.json                 # roster: people + roles, last apps used
    2026-12-08 1430 Zoom/
      meeting.json               # written by the app
      mic.m4a, system.m4a        # CAF while recording, AAC after encode
      transcript-raw.md, speakers.json, transcript-clean.md
      summary.md, summary.html, summary.pdf, transcript-clean.pdf
      status.json                # pipeline progress
      work/                      # chunks, raw API responses, pipeline.log
  Inbox/                         # imports without a project
```

## CLI

```bash
cd pipeline
uv run earshot-process "<meeting dir>"                 # resume from the first unfinished step
uv run earshot-process "<meeting dir>" --from clean     # redo naming, cleanup, summary, PDFs
uv run earshot-process --import call.m4a --project Acme # import an existing recording
```

Exit codes: `0` done, `75` retryable (network, 5xx, 429, or the meeting is already being processed), `1` failed.

Secrets for CLI use (the app passes keys as environment variables instead):
- `~/.config/secrets/openai.env` → `OPENAI_API_KEY=…` (mode 600); `~/.config/secrets/anthropic.env` likewise.
- Telegram (owner's machine only): `TG_CLAUDE_BOT_TOKEN` in `~/.config/secrets/claude-mate-bot.env` and
  `OWNER_CHAT_ID` in `~/Projects/Floatrx/claude-bot/.env`. Without them the telegram step is skipped.

## Develop

```bash
cd pipeline && uv run pytest -q
cd app && xcodegen generate && xcodebuild -scheme Earshot -destination platform=macOS test
```

`app/Earshot.xcodeproj` is generated from `app/project.yml` and not committed. The build copies `pipeline/` into
`earshot.app/Contents/Resources/pipeline`; its venv lives in `~/Library/Application Support/earshot/venv`.

Demo / screenshot launch (no auto-processing, window open, a separate meetings folder):

```bash
earshot.app/Contents/MacOS/earshot -meetingsRoot /path/to/demo -detailTab speakers -openMain -demo
```
