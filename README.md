# EarShot

**Record a call on your Mac. Get a transcript with names and a summary with tasks.**

![EarShot: a call's summary with who-spoke-when, participant faces and tasks](docs/screenshot-dark.png)

EarShot is a free, open-source macOS menu-bar app. It records a call as two tracks, **your microphone** and **the
call app's sound** (Zoom, Meet in a browser, Telegram, Slack, Teams, FaceTime…). After the call it:

1. transcribes both tracks with speaker separation;
2. names the speakers;
3. writes a clean transcript and a summary (TL;DR, tasks, decisions, open questions, risks);
4. renders both as PDFs.

The app works in Ukrainian; the summaries are in Ukrainian too.

- 🎙 **No virtual audio driver.** It uses macOS Core Audio process taps (macOS 14.4+).
- 🧠 **Summaries on your subscription.** By default the summary is written by the [Claude Code](https://claude.com/claude-code) CLI
  (`claude -p`), so it costs nothing extra. Anthropic API and OpenAI are options.
- 👥 **Names and faces.** Speakers get names, roles and a face (black-and-white Notionists set). A people directory
  keeps one face and role per person across all projects.
- 💬 **Ask your calls.** «Запитати» answers questions about one call or a whole project, on your Claude or
  ChatGPT subscription (`claude -p` / `codex exec`).
- 📊 **Charts.** Who spoke when (click a moment to open the transcript there), a project overview with minutes per
  week and the regulars, and a live level wave while recording.
- ✅ **Tasks, ready for an AI session.** Every summary has a «Задачі» section. «Скопіювати для AI» puts a prompt
  with the summary and transcript paths on the clipboard.
- 🗂 **A board for your calls.** TODO / IN PROGRESS / DONE: drag a call to show whether you have worked through
  it, and keep your own dated notes on it.
- 📁 **Projects.** Calls are grouped by project. Rename a call or a project, add a note, drag a call to another
  project.
- 🔒 **Local first.** Recordings and texts stay in `~/Meetings`. Only the audio goes to OpenAI for transcription,
  and the transcript goes to the summary model you pick.

## Requirements

- macOS 14.4 or later (tested on Apple silicon, macOS 26).
- Xcode 26 or later to build it, plus `brew install xcodegen uv ffmpeg`.
- Google Chrome, which renders the PDFs.
- An **OpenAI API key** for transcription (`gpt-4o-transcribe-diarize`), with credits on the account. See
  [Get an API key](#get-an-api-key).
- Optional: the Claude Code CLI (`claude`), logged in, to write summaries on your Claude subscription.

## Build and install

```bash
git clone https://github.com/floatrx/earshot.git
cd earshot
scripts/build-app.sh --install      # builds Release and copies earshot.app to /Applications
open /Applications/earshot.app
```

The build is signed **ad-hoc**, so no Apple developer account is needed. To sign with your own certificate, edit
`app/Signing.xcconfig` (created on the first build, not committed):
`CODE_SIGN_IDENTITY = Apple Development` and `DEVELOPMENT_TEAM = <your team id>`.

> With ad-hoc signing macOS asks for the microphone and audio permissions again after each rebuild.
> A certificate keeps the permissions between builds.

## First run

1. Click the waveform icon in the menu bar. The window opens.
2. Click ⚙︎ (Settings) and open «Ключі». Paste your OpenAI API key ([how to get one](#get-an-api-key)). Keys
   are stored in the macOS Keychain.
3. In «Загальне», set your name (it labels your mic in transcripts), the summary model and «Запускати при вході».
4. In «Люди», mark yourself with «Це я» and add your teammates (default role, other spellings of their name).
5. On the first recording macOS asks for two permissions: **Microphone** and **System Audio Recording Only**.
   Allow both.

## Get an API key

**OpenAI (required).** Transcription runs on the OpenAI API, which is billed separately from a ChatGPT
subscription.

1. Sign in at [platform.openai.com](https://platform.openai.com).
2. Open [Billing](https://platform.openai.com/account/billing), add a payment method and buy credits. The minimum
   is $5, which covers about 7 hours of calls. Without credits every request fails.
3. Open [API keys](https://platform.openai.com/api-keys) and press **Create new secret key**.
4. Pick the permissions. The safest choice is **Restricted** with **Model capabilities → Request** and everything
   else at None. That covers transcription and, if you pick it, the OpenAI summary.
5. Copy the key (`sk-…`). OpenAI shows it only once.
6. In EarShot open ⚙︎ → «Ключі», paste the key and press «Зберегти». «Де взяти ключ ↗» under the field opens the
   same page.

**Anthropic (optional).** Needed only if the summary model is set to the Anthropic API. With the default,
`claude -p` runs on your Claude subscription and needs no key. Create one in the
[Claude Console → API keys](https://platform.claude.com/settings/keys) (the account needs credits too) and paste
it into the second field.

## Use

- **A call starts:** a «Записати?» panel appears, with the project picked from the last call in that app.
  «Записати» starts recording; «Не зараз» stays quiet until that call ends.
- **Context before the call:** the panel also shows what is still open from the project's last call: unchecked
  tasks (⚠ when nobody took one), open questions, your latest note and the board. «Коротко від AI» writes a short
  brief from the recent calls (`claude -p`, ~20 s; the answer stays in «Запитати»). While recording, the clipboard
  button in the toolbar shows the same card; «Підготуватися до дзвінка…» in the project menu opens it any time.
- **Manual:** pick a project in the toolbar and press «Записати». This records all system audio.
- **Stop:** press «Зупинити». A detected call also stops by itself 60 s after the call app releases the mic.
- **Processing** runs by itself: encode → transcribe → merge → names and cleanup → summary → PDFs. Progress shows
  on the call («Розпізнавання 1/2»). Network errors are retried after 1, 5, 15 and 60 minutes.
- **Speakers:** open «Учасники», press ▶ to hear a phrase, pick the person and the role, then
  «Зберегти і оновити PDF». Renaming relabels the texts; nothing is transcribed again.
- **Rename a project:** «Перейменувати…» in the project's menu (right-click in the sidebar, or the project picker).
  The folder, the archive and every call move to the new name; ready PDFs keep the old name in their header.
- **Mark a moment:** while recording, press **⌃⌥B** in any app (or 🔖 in the toolbar). The summary gets
  «Позначені моменти», the transcript shows 🔖 on that line and the timeline an orange tick. The hotkey is taken only
  while recording.
- **Listen from any moment:** hover a transcript line and press ▶, or click the who-spoke-when timeline. A player bar
  opens under the transcript (⌥Space plays / pauses).
- **Archive or delete:** a call's menu (right-click, or ⋯ in its header) has «Архівувати» and «Видалити назавжди».
  Archived calls leave every list; open them from «Архів» in the project menu and «Відновити» puts one back.
  «Видалити назавжди» asks first, then removes the folder for good (not to the Trash).
- **The app quit mid-call?** On the next start «Запис перервано» offers «Обробити те, що є».

Without headphones the mic also hears the other side. The pipeline drops mic phrases that overlap the call audio
by more than half.

**Known limit:** Safari calls are not detected, because Safari plays audio from WebKit helper processes. Record
them manually.

## Project overview

«Огляд проєкту» at the top of the call list: calls, hours, tasks in summaries and this month's cost; minutes of
calls per week; who is on the calls most often.

![«Огляд проєкту»: tiles, minutes per week and the regulars](docs/screenshot-overview.png)

## Board and notes

Switch the call list to «Дошка» (the ▥ button next to the project). Every call is a card in **TODO**,
**IN PROGRESS** or **DONE**; new calls start in TODO. Drag a card to another column: it lifts, the column opens a
gap where it will land, and a card dropped in DONE gets a ✓. Click a card to open the call; «← Дошка» brings you
back. The status is also in a call's menu («Статус»), so you can change it from the list.

«Замітки» is a call's own feed: dated notes you can edit or delete, plus a grey line for every status change.
The summary's «Задачі» show up at the top of «Замітки» as checkboxes; a card on the board shows `✓ 2/4`, and when every
task is checked it offers «в DONE». The notes, the status and the done tasks go into «Скопіювати для AI» and into
«Запитати».

![«Дошка»: a call dragged into DONE](docs/screenshot-board.png)

## Export and import

Move calls to another Mac, keep a backup, or give a call to a colleague as one `.zip`:

- **One call**: its menu → «Експортувати».
- **A project**: the project menu → «Експортувати «Project»» (its archived calls come along).
- **Everything**: the project menu → «Експортувати все» (all projects, Inbox and the archive).

The archive holds the audio, transcripts, summaries, speakers, the project's icon, colour and people, and
`earshot-export.json` (what is inside). «Включити мої замітки й чат» adds your notes, board status, done tasks and
the AI chat history; turn it off for a colleague. Only processed calls go in: a call being recorded, processed or
not finished yet is listed as skipped.

Import with the project menu → «Імпортувати», or drop the `.zip` on the window. You see every project with
the number of new calls before anything is written. Calls go to their own projects; a missing project is created.
A call that already exists is skipped, never overwritten, and your own projects and faces stay as they are.
Imported calls are never processed again and never sent to Telegram.

## Ask about a call or a project

The «Запитати» tab answers questions with the Claude Code CLI (`claude -p`, your Claude subscription) or, if you
pick it, the Codex CLI (`codex exec`, your ChatGPT subscription). Answers stream in and cite the moment, e.g.
`[03:35]`.

- **«Цей дзвінок»** sends this call's summary and full transcript.
- **«Увесь проєкт»** sends the summaries of every call in the project. The model may open a full transcript, and
  it can read only files in that project's folder.
- Neither CLI can run commands or change files: Claude gets no tools (only Read in the project scope), and Codex
  runs in a read-only sandbox.
- The history is kept per call (`work/chat.json`) and per project (`chat.json`). «Очистити» removes it.

From the terminal: `echo "Які задачі на мені?" | uv run earshot-ask --meeting "<meeting dir>"` (or `--project`,
`--provider codex`).

![«Запитати»: questions about a call, answered with timestamps](docs/screenshot-chat.png)

## Costs

| What | Price |
|---|---|
| Transcription | OpenAI `gpt-4o-transcribe-diarize`, $0.006 per minute of audio and per track: about **$0.70 for a one-hour call** |
| Summary | Free on a Claude subscription (`claude -p`), or pay per token with Anthropic API or OpenAI |

Settings → «Ключі» shows what this Mac spent this month. It is an estimate from the calls earshot made. OpenAI
has no API for the remaining balance; see your [OpenAI usage page](https://platform.openai.com/usage).

## Telegram (optional)

The pipeline can send both PDFs to a Telegram chat. Create `~/.config/secrets/earshot-telegram.env` (mode 600):

```bash
EARSHOT_TELEGRAM_TOKEN=123456:ABC...     # your bot's token
EARSHOT_TELEGRAM_CHAT_ID=123456789       # the chat to send to
```

Without this file the Telegram step is skipped.

## Where things live

```
~/Meetings/
  people.json                    # the people directory: face, default role, other spellings
  <Project>/
    project.json                 # project roster (roles that differ in this project), icon, colour
    2026-12-08 1430 Zoom/
      meeting.json               # app → pipeline: tracks, times, title, note, topic
      mic.m4a, system.m4a        # the recording (CAF while recording)
      speakers.json              # who is who
      notes.json                 # your board status and notes (written by the app only)
      transcript-clean.md/.pdf, summary.md/.html/.pdf
      status.json                # pipeline progress
      work/                      # chunks, raw API responses, usage.json, pipeline.log
```

## Command line

The pipeline is a Python CLI and works without the app:

```bash
cd pipeline
uv run earshot-process "<meeting dir>"                  # resume from the first unfinished step
uv run earshot-process "<meeting dir>" --from clean      # redo names, cleanup, summary, PDFs
uv run earshot-process --import call.m4a --project Acme  # process an existing recording
```

Keys for CLI use: `OPENAI_API_KEY` in the environment or in `~/.config/secrets/openai.env`. An Anthropic key
works the same way (`ANTHROPIC_API_KEY`, `anthropic.env`).

Exit codes: `0` done; `75` retryable (network, 5xx, 429, or the call is already being processed); `1` failed.

## How it works

- **`app/`** is Swift 6 and SwiftUI, generated with XcodeGen from `app/project.yml`. It detects calls, records
  them, manages projects and people, and runs the pipeline.
- **`pipeline/`** is Python, run with `uv`. It owns everything after the recording.

The app and the pipeline share no code: they talk through the JSON files in the meeting folder. The build copies
the pipeline into `earshot.app/Contents/Resources/pipeline`; its virtualenv lives in
`~/Library/Application Support/earshot/venv`.

## Develop

```bash
cd pipeline && uv run pytest -q
cd app && xcodegen generate && xcodebuild -project Earshot.xcodeproj -scheme Earshot -destination platform=macOS test
```

`demo/Meetings` holds a made-up team (Acme Mobile, Design) with processed calls, faces and a chat. Open it
without touching your own calls. `-showRecordPrompt <bundle id>` opens the «Записати?» panel as if that app started a call. `-demo` processes nothing (no API calls, no Telegram); `-appearance light|dark` forces the look for
screenshots:

```bash
/Applications/earshot.app/Contents/MacOS/earshot -demo -openMain -meetingsRoot "$PWD/demo/Meetings" \
  -detailTab summary -appearance dark
```

The screenshots in `docs/` come from this demo, never from real calls.

## Credits

- Faces: [Notionists](https://heyzoish.gumroad.com/l/notionists) by Zoish, CC0 1.0, generated with
  [DiceBear](https://www.dicebear.com). See `pipeline/earshot/assets/avatars/LICENSE.md`.

## License

[MIT](LICENSE): free to use, change and share, commercially or not.
