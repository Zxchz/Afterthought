<div align="center">

<img src="assets/logo.png" width="128" height="128" alt="Afterthought app icon">

# Afterthought

**A quiet observer for the conversations you record.**

Afterthought turns what your Plaud NotePin hears into something you can ask about. It notices what you promised and what others asked of you, and it never acts until you say so.

![iOS 26+](https://img.shields.io/badge/iOS-26%2B-0b0d12?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6-f05138?style=flat-square&logo=swift&logoColor=white)
![Local first](https://img.shields.io/badge/local-first-8c9cff?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-4c5566?style=flat-square)

<img src="assets/home.png" width="250" alt="Home: coming up dates and follow-ups heard in recordings">&nbsp;&nbsp;
<img src="assets/recording.png" width="250" alt="A transcript with speakers and timestamps">&nbsp;&nbsp;
<img src="assets/chat.png" width="250" alt="A cited answer in chat">

</div>

---

## What it does

- 🎙️ **Hears.** Recordings come in from your NotePin through Plaud, from Files, or from the built-in recorder. They're transcribed on your iPhone with Apple Speech or Parakeet.
- 🗂️ **Organizes.** Each recording is split into conversations, with speakers, timestamps and a title. Your own voice is marked as **You**.
- 👀 **Notices.** Home lists the dates that came up, what people asked of you and what you promised. Each one opens the moment it was said.
- 💬 **Answers.** Ask anything you heard: "What's on the midterm?", "What did Sam ask me to do?", "How do I come across when I argue?" Answers cite the exact passage.
- 🧠 **Remembers.** It suggests facts about you and the people in your life. Only the ones you confirm are kept.
- ✅ **Suggests, never acts.** A request heard in a recording becomes a suggestion. Nothing reaches Reminders, Calendar or TickTick until you approve it, and every change is read back before it counts as done.

## Private by design

| | |
|---|---|
| **On your iPhone** | Transcripts, memories and chats stay in a local database protected by iOS file encryption. There's no Afterthought account, no server and no analytics. |
| **Audio** | Audio from Plaud is removed once it's transcribed, because Plaud keeps the original. Audio you record in Afterthought stays. |
| **AI** | On-device Apple Intelligence by default. You can switch to your ChatGPT plan, a model on your own computer, or an API key. Sharing excerpts with a cloud model is a separate choice. |
| **Without AI** | Import, transcription, search, review and approvals all work without any model. |
| **Backups** | Encrypted backups go to a folder you choose, under a recovery key only you hold. See [backup and recovery](BACKUP.md). |

## Get started

1. Open `Afterthought.xcodeproj` in **Xcode 27.1** and follow the [setup guide](SETUP.md) to sign it for your iPhone.
2. In **Apps**, connect **Plaud**. Then choose **Settings › NotePin and imports › Start automatic imports**.
3. Choose a model in **Settings › AI model**. On this iPhone is the default. **ChatGPT plan** uses your Go, Plus, Pro or Business subscription.
4. Open a recording, tap your own speaker label and choose **Me**, so Afterthought knows which lines are yours.
5. Ask something on Home.

> [!NOTE]
> This is a personal evaluation build (0.4). Read [what's been checked](STATUS.md) before relying on it for deadlines or sensitive recordings. Get consent before recording people.

## Build and test

You need an Apple silicon Mac with Xcode 27.1. The tests are standalone Swift executables that use synthetic data. They need no account or network.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
work=$(mktemp -d)

# App
xcodebuild -project Afterthought.xcodeproj -scheme Afterthought -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO build

# Core tests
for test in ClarityTests SpeakerCarryTests TopicReorganizeTests MemoryImportTests RecallTests ProximityTests \
            BriefTests Recovery Deterministic Everyday DriveRecovery Conversations RecordingSyncTests \
            PeopleLookup MemoryScanTests LibraryPerformance SubscriptionAuth CalendarSplit
do
  xcrun swiftc -parse-as-library App/Core/*.swift "Tests/$test.swift" -o "$work/$test" && "$work/$test"
done

# Backup format, checked by an independent reader
xcrun swiftc -parse-as-library App/Core/*.swift Tests/Backup.swift -o "$work/Backup"
"$work/Backup" "$work/synthetic" && node Tests/Desktop.mjs "$work/synthetic"
python3 -B Tests/PlaudInbox.py
```

<details>
<summary>Speech and answer-quality tests</summary>

```sh
# Speech import with synthetic audio
say -o "$work/sample.aiff" "I have an essay due tonight. Add it to TickTick."
for test in Benchmark Ingestion Long
do
  xcrun swiftc -parse-as-library -O App/Core/*.swift App/Audio/Transcriber.swift "Tests/$test.swift" -o "$work/$test" \
    && "$work/$test" "$work/sample.aiff"
done

# Answer eval on synthetic fixtures (needs Apple Intelligence on the Mac)
xcrun swiftc -parse-as-library -D FIXTURES App/Core/*.swift Tests/MemoEval.swift -o "$work/MemoEval" && "$work/MemoEval" local
```

To sign for a device, put `DEVELOPMENT_TEAM = <your team ID>` in `Config/Local.xcconfig`, which git ignores. The only package dependency, FluidAudio, is pinned to 0.18.7.

Debug builds offer test switches, all compiled out of Release:
- `AFTERTHOUGHT_FIXTURE_LIBRARY` loads a synthetic library in the Simulator.
- `AFTERTHOUGHT_FIXTURE_TRANSCRIPT` supplies a transcript when speech assets are missing.
- `AFTERTHOUGHT_QUESTIONS=1` runs a list of questions through chat and saves the answers.

</details>

## Project map

| Folder | What's inside |
|---|---|
| `App/Core` | Pure logic: retrieval, briefs, policy, the outbox, storage. Tested on the Mac. |
| `App/Support` | The app's store: import, transcription, chat, memory, backups. |
| `App/Views` | SwiftUI screens. |
| `App/Intelligence` | Model providers: Apple, ChatGPT plan, your computer, API keys. |
| `App/Connections` | Plaud, Reminders, Calendar, TickTick and MCP apps. |
| `Tests` | Standalone test programs and fixtures. |

**More reading:** [Status](STATUS.md) · [Product spec](SPEC.md) · [Architecture](ARCHITECTURE.md) · [Plan and gates](PLAN.md) · [Priorities](HANDOFF.md) · [Backups](BACKUP.md) · [Research](research/2026-12-12-technical-afterthought.md) · [Agent instructions](AGENTS.md)

## License

[MIT](LICENSE)
