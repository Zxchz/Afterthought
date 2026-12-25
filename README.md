<div align="center">

<img src="assets/logo.png" width="112" height="112" alt="Afterthought app icon">

# Afterthought

**Where you look when you half-remember something someone said.**

An iPhone app that transcribes what your Plaud NotePin hears, answers questions about it,<br>and shows you the exact moment each answer came from.

![iOS 26+](https://img.shields.io/badge/iOS-26%2B-0b0d12?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6-f05138?style=flat-square&logo=swift&logoColor=white)
![Transcribed on device](https://img.shields.io/badge/transcription-on--device-8c9cff?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-4c5566?style=flat-square)

[Features](#features) · [Privacy](#privacy) · [Get started](#get-started) · [Build and test](#build-and-test) · [Documentation](#documentation)

<br>

<table>
<tr>
<td width="25%"><img src="assets/home.png" alt="Home: recordings by day, each with a title and a one-sentence summary"></td>
<td width="25%"><img src="assets/answer.png" alt="An answer about an exam, with the quoted moment it came from"></td>
<td width="25%"><img src="assets/person.png" alt="A person's page, with what to know about them and shared conversations"></td>
<td width="25%"><img src="assets/insights.png" alt="Insights: two suggestions, each with a reason and a quote"></td>
</tr>
<tr>
<td align="center"><b>Home</b><br><sub>Every recording, named</sub></td>
<td align="center"><b>Ask</b><br><sub>Answers with their source</sub></td>
<td align="center"><b>People</b><br><sub>A page for each person</sub></td>
<td align="center"><b>Insights</b><br><sub>Only what's worth it</sub></td>
</tr>
</table>

<sub>Real screens from the iOS Simulator. The people, recordings and AI wording are made up.</sub>

</div>

## Why it exists

A wearable recorder hears everything, and most of it never matters again. Afterthought doesn't turn that into a feed, a to-do list or a daily briefing. It waits until you want to recall something, then takes you to it. You can ignore it for two weeks and come back to nothing overdue.

## Features

### Find and ask

- **Search or ask in your own words.** "What does the exam cover?" searches every conversation at once.
- **Every answer shows its source.** Tap it to open that moment in the transcript. If Afterthought can't find something, it says so.
- **People have their own pages.** Add what's worth knowing about someone, see your conversations together, and ask about them.
- **Insights are rare on purpose.** At most three at a time, each with a reason and a quote. Often there are none. Dismiss one and it stays gone.

### Record and transcribe

- **Recordings arrive from Plaud** when you open the app. You can also import files, watch a folder, or record in the app.
- **Transcription runs on your iPhone,** with a choice of English speech models. Download the ones you want and delete the ones you don't.
- **Switch apps while it works.** Transcription continues for as long as iOS allows. Locking the phone pauses it, and it picks up where it stopped.
- **Voices and music.** With speaker recognition on, name a voice once and later recordings can recognize it. Song lyrics are labelled and kept out of summaries.

| Speech model | Best for |
|---|---|
| **Nano** (Cohere Transcribe 2 Nano) | Long or messy recordings. Fewer mistakes, but slower. 585 MB download. |
| **Parakeet** | Speed. Optional download. |
| **Apple Speech** | Starting right away, using Apple's own speech model. |

### Keep the audio, not the bulk

- **About three times smaller.** Once a recording from Plaud is transcribed, its audio is compressed from about 14 MB an hour to about 5. You can still replay it or transcribe it again.
- **See what's on your phone.** Settings › Audio separates recordings with audio from those with only a transcript, and downloads missing audio from Plaud.
- **Redo everything.** After switching to a better model, transcribe your whole library again. Missing audio is downloaded first.
- **Originals stay safe.** Audio recorded in Afterthought is the only copy, so it's never compressed or cleaned up.

### Act, with your approval

- **Ask for changes in plain words.** "Add my new assignments to TickTick" prepares each task for you to check. Nothing is sent until you approve it.
- **Connect the apps you use:** Apple Reminders and Calendar, Todoist, TickTick, Notion, Linear, Jira and Confluence, Zapier, or any service with an MCP server.
- **Recordings never act on their own.** Nothing said near the microphone can trigger a change.

## Privacy

There's no Afterthought account, server or analytics.

| | What happens |
|---|---|
| **Your library** | Transcripts, chats and what you tell it stay on your iPhone, protected by iOS file encryption. |
| **Audio** | Transcribed on the iPhone and never sent to an AI model. |
| **AI** | Apple's on-device model by default. You can choose your ChatGPT plan, a model on your own computer, or your own API key instead. |
| **Cloud models** | Choosing one lets it read your recordings' text, and the app says so first. You can turn that off. |
| **Without AI** | Importing, transcribing, searching and approving all still work. |
| **Backups** | Optional and encrypted, in a folder you choose, with a key only you hold. [How backups work](BACKUP.md) |

```mermaid
flowchart LR
  A[Plaud, files or<br>built-in recorder] --> B[Transcribed<br>on iPhone]
  B --> C[(Private library<br>on iPhone)]
  C --> D[Search, answers,<br>people, insights]
  D <-. text only,<br>if you allow it .-> E[Cloud model]
  D --> F{You approve}
  F --> G[Reminders, Calendar<br>and other apps]
```

## Get started

Afterthought isn't on the App Store. You build it yourself with Xcode and a free or paid Apple developer account.

1. Open `Afterthought.xcodeproj` in **Xcode 27.1 or later**, choose your signing team, and run it on your iPhone. The [setup guide](SETUP.md) has the details.
2. Tap **Bring in recordings** and choose Plaud, a file or a folder. Plaud needs its Cloud Sync turned on.
3. Pick a speech model in **Settings › Transcription**.
4. Ask something you half-remember. For written answers, titles and better insights, choose a model in **Settings › AI model**. On the iPhone alone, you see the matching moments instead.

> [!IMPORTANT]
> Afterthought is an early, personal project. Transcripts, answers and insights can be wrong, and accuracy has been scored only on synthetic recordings. Check the original moment before relying on anything important, and get consent before recording people. See [what's been tested](STATUS.md).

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
| `App/Core` | Search, answers, insights, approvals and storage. No interface code, and tested on the Mac. |
| `App/Audio` | Transcription, speaker recognition, music detection and audio compression. |
| `App/Support` | The app's state: imports, reprocessing, speech models, chat and backups. |
| `App/Views` | SwiftUI screens. |
| `App/Intelligence` | AI model providers. |
| `App/Connections` | Plaud, Apple Reminders and Calendar, and apps connected through MCP. |
| `Tests` | Standalone test programs and made-up recordings. |

## Documentation

| | |
|---|---|
| **Using it** | [Setup guide](SETUP.md) · [Backups and recovery](BACKUP.md) |
| **How it's built** | [Architecture](ARCHITECTURE.md) · [Product spec](SPEC.md) · [Direction](prompts/direction.md) |
| **Evidence** | [Status and test results](STATUS.md) · [Accuracy scores](evals/messy/README.md) · [Speech model research](research/2026-12-24-better-than-parakeet.md) · [Audio compression](research/2026-12-24-small-audio.md) |
| **Contributing** | [Plan](PLAN.md) · [Priorities](HANDOFF.md) · [Agent instructions](AGENTS.md) |

## License

[MIT](LICENSE). Speech and speaker models run through [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0).

<sub>Afterthought is an independent project. It isn't affiliated with or endorsed by Plaud, Apple, OpenAI or Cohere.</sub>
