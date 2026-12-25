<div align="center">

<img src="assets/logo.png" width="128" height="128" alt="Afterthought app icon">

# Afterthought

**Where you look when you half-remember something someone said.**

Afterthought searches everything your Plaud NotePin heard and takes you to the moment. When you happen to open it, it may show one thing worth a few seconds. Usually it shows nothing, and it never acts until you say so.

![iOS 26+](https://img.shields.io/badge/iOS-26%2B-0b0d12?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6-f05138?style=flat-square&logo=swift&logoColor=white)
![Local first](https://img.shields.io/badge/local-first-8c9cff?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-4c5566?style=flat-square)

<img src="assets/home.png" width="250" alt="An earlier version of Home, with recordings by day">&nbsp;&nbsp;
<img src="assets/recording.png" width="250" alt="A transcript with speakers and timestamps">&nbsp;&nbsp;
<img src="assets/chat.png" width="250" alt="An answer with the moment it came from">

</div>

---

## What it does

- 🔎 **Finds what was said.** Type a few words to search, or ask a question: "What does the exam cover?" Every answer opens the moment it came from. If it can't find something, it says so.
- 🎙️ **Keeps your recordings.** They come from your NotePin through Plaud, from Files, or from the built-in recorder, and are transcribed on your iPhone. Home lists them by day, each with a title and one sentence about it.
- 👥 **Has a page for each person.** Write down what it should know about them, find your conversations together, and ask about them.
- 💡 **Speaks up only when it's worth it.** Insights holds at most three things, each with its reason and the moment it came from. Often it's empty. One tap dismisses one for good.
- 🎵 **Knows music from talk.** Song lyrics are labelled and ignored.
- 🗣️ **Remembers voices.** Name a speaker once and it can recognize them in later recordings, all on your iPhone.
- ✅ **Does things when you ask.** "Add my new assignments to TickTick" prepares each one, and nothing is added until you approve it. This needs a cloud model or one on your own computer.
- 💤 **Leaves nothing to catch up on.** No briefing, badges or review queue.

## Private by design

| | |
|---|---|
| **On your iPhone** | Transcripts, memories and chats stay in a local database protected by iOS file encryption. There's no Afterthought account, no server and no analytics. |
| **Audio** | After transcribing, audio from Plaud is made about three times smaller and kept, so you can replay it or transcribe it again. Settings › Audio shows which recordings have audio here, downloads what's missing and sets how long it stays. Audio you record in Afterthought is never changed. |
| **AI** | On-device Apple Intelligence by default. You can switch to your ChatGPT plan, a model on your own computer, or an API key. Choosing a cloud model lets it read your recordings' text, and you can turn that off. Audio is never sent to it. |
| **Without AI** | Import, transcription, search, review and approvals all work without any model. |
| **Backups** | Encrypted backups go to a folder you choose, under a recovery key only you hold. See [backup and recovery](BACKUP.md). |

## Get started

1. Open `Afterthought.xcodeproj` in **Xcode 27** and follow the [setup guide](SETUP.md) to sign it for your iPhone.
2. On the first screen, tap **Bring in recordings** and choose Plaud, a file or a folder. Later it’s under **Settings › Plaud and imports**. Plaud then keeps importing whenever you open the app.
3. Ask something you half-remember. On the iPhone alone you get the moments it heard. A cloud model, if you allow one, writes the answer from them.
4. Optional: in a recording, tap your own speaker label and choose **Me**, so it knows which lines are yours. Choose a stronger model in **Settings › AI model**.

> [!NOTE]
> This is a personal evaluation build. Insights are few and can still be wrong, and all scores so far come from synthetic recordings. Read [what's been checked](STATUS.md) before relying on it for deadlines or sensitive recordings. Get consent before recording people.

## Build and test

You need an Apple silicon Mac with Xcode 27.1 or later (last checked with 27.3). The tests are standalone Swift executables that use synthetic data. They need no account or network.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
work=$(mktemp -d)

# App
xcodebuild -project Afterthought.xcodeproj -scheme Afterthought -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO build

# Core tests
for test in ClarityTests SpeakerCarryTests TopicReorganizeTests MemoryImportTests RecallTests ProximityTests \
            BriefTests Recovery Deterministic Everyday DriveRecovery Conversations RecordingSyncTests \
            PeopleLookup LibraryPerformance SubscriptionAuth CalendarSplit FindsTests ConnectionTests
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
| `App/Core` | Pure logic: finds, search, answers, policy, the outbox, storage. Tested on the Mac. |
| `App/Support` | The app's store: import, transcription, speech models, chat, memory, backups. |
| `App/Views` | SwiftUI screens. |
| `App/Intelligence` | Model providers: Apple, ChatGPT plan, your computer, API keys. |
| `App/Connections` | Plaud, Reminders, Calendar, TickTick and MCP apps. |
| `Tests` | Standalone test programs and fixtures. |

**More reading:** [Status](STATUS.md) · [Product spec](SPEC.md) · [Architecture](ARCHITECTURE.md) · [Plan and gates](PLAN.md) · [Priorities](HANDOFF.md) · [Backups](BACKUP.md) · [Research](research/2026-12-12-technical-afterthought.md) · [Agent instructions](AGENTS.md)

## License

[MIT](LICENSE)
