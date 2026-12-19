# Afterthought

A private, local-first companion for your recordings, notes and connected apps. Memo, its assistant, answers from your library with sources, remembers what you confirm, and prepares changes in your apps for your approval.

**0.4 · personal evaluation build** · iOS 26+ · Local speech recognition. No Afterthought account or required subscription. Read [what was checked](STATUS.md) before using this for deadlines or sensitive recordings.

## Try it

Open Afterthought.xcodeproj in Xcode 27.1. The earlier unsigned build predates automatic Plaud imports. Follow the [personal setup guide](SETUP.md). Keep the signing identity and bundle identifier consistent for updates. Preserve a backup before testing an upgrade. See [backup and recovery](BACKUP.md). On a replacement installation, open **Settings → Backups** before creating anything. On an existing library, save the recovery key separately and verify an encrypted copy outside the app. Audio needs its own archive.

1. Open Memo and choose **Try an example**. This is an isolated demonstration. **Type a task** starts an editable reminder. Check **Activity** in the menu for pending actions and receipts.
2. For automatic NotePin imports, connect **Plaud** in **Apps**, then choose **Settings → NotePin and imports → Start automatic imports**. The first check skips existing items. Use **Import latest recording** once to test an existing item. [Setup and live verification](research/NOTEPIN-LIVE.md).
3. Open a recording, tap a timestamp to play it and hold a line to save a linked note, bookmark, memory or reminder proposal. Choose Apple Speech, Parakeet English or Parakeet Multilingual in **Settings → Transcription**. Parakeet downloads its model once. Use **More → Preview transcript** in an existing recording to compare an excerpt from the playhead. Get consent before recording.
4. Try “Remember that I prefer meetings after lunch”, then “Actually, I prefer meetings before lunch”. Review the change. “What do you remember about me?” lists the latest confirmed facts. “Search my recordings for charger” and “Search my chats for Orion” find literal matches. These paths work without a chat provider.
5. Tap the model under **Memo** or open **Settings → Intelligence**. On-device processing is the default. For another service, choose **Choose another provider**, enter an address or personal key if needed, check its model list, choose a model and tap **Save**. A model listing doesn’t test inference. Context sharing and automatic recording summaries are separate choices. To use a subscription instead of an API key, choose **ChatGPT plan** and tap **Continue with ChatGPT** (Go, Plus, Pro or Business), or choose **Ollama Cloud** with a key from an Ollama Pro or Max account. **OpenRouter** can sign in to create its key. Claude, Gemini and GitHub Copilot subscriptions don’t allow other apps. Use a Claude Console key instead, which Max, Ultra and Team monthly API credits can cover.
6. In **Apps**, connect only services you trust. Search is local unless you explicitly search the public MCP Registry. Mention a connected app by name in chat. Review the exact server request, then check the reply in Activity. A generic submission is unverified. Calendar, Reminders and TickTick have dedicated readback paths.
7. In **Settings → Automations**, test a phrase before enabling a direct chat rule. Recordings can only suggest or preview. Shortcuts request confirmation separately. **Settings → Appearance** switches from the default dark theme to light.

## Voice, Memory and People

- In a transcript, tap a speaker group and choose **Me**. With an enrolled profile, Afterthought checks other recordings on this device. The switch beside Me lets you decide whether those lines improve your profile. Speaker recognition needs locally available audio. Progress appears under People. Confirmed names and explicit “Not sure” labels stay in place.
- On first open after updating, Afterthought checks saved transcripts locally for missed memory suggestions. **Memory** shows progress. Reopening resumes unfinished recordings. No audio import or transcription is needed.
- In **Memory**, swipe a suggestion left to keep it or right to dismiss it. Buttons work too. **Edit** lets you add detail, name the person it concerns and check the original passage. Undo applies to the most recent quick decision while the view is open.
- **Questions** appears when the same name occurs in multiple transcript lines. Review the quoted moments. Confirm the suggested relationship, supply your own answer or dismiss the question. An answer becomes a confirmed memory linked to a person. A mention never enrolls a voice.
- **People** searches names, confirmed facts, topics, speech and mentions. Try “Who teaches me government?” or “robotics”. Memo can answer a matching “Who” question from confirmed facts offline. The index is built in memory and uses English sentence embeddings where available. No external service is needed.

## Build and verify

Run from this directory on an Apple silicon Mac with Xcode 27.1. Use Node.js 22+ for the independent recovery check and Python 3 for the Plaud double. The Swift tests are standalone executables built with `swiftc`. Together they use temporary storage and synthetic data, and need no account or network.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
work=$(mktemp -d)
xcodebuild -project Afterthought.xcodeproj -scheme Afterthought -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO build
for test in ClarityTests SpeakerCarryTests TopicReorganizeTests MemoryImportTests RecallTests ProximityTests BriefTests Recovery Deterministic Everyday DriveRecovery Conversations RecordingSyncTests PeopleLookup MemoryScanTests LibraryPerformance SubscriptionAuth CalendarSplit
do
  xcrun swiftc -parse-as-library App/Core/*.swift "Tests/$test.swift" -o "$work/$test" && "$work/$test"
done
xcrun swiftc -parse-as-library App/Core/*.swift Tests/Backup.swift -o "$work/Backup"
"$work/Backup" "$work/synthetic"
node Tests/Desktop.mjs "$work/synthetic"
python3 -B Tests/PlaudInbox.py
say -o "$work/sample.aiff" "Memo, I have an essay due tonight. Add it to TickTick."
for test in Benchmark Ingestion Long
do
  xcrun swiftc -parse-as-library -O App/Core/*.swift App/Audio/Transcriber.swift "Tests/$test.swift" -o "$work/$test" && "$work/$test" "$work/sample.aiff"
done
```

The Memo answer eval runs the on-device model on synthetic fixtures and writes scores to `evals/memo/<label>.json`. It needs a Mac with Apple Intelligence on:

```sh
xcrun swiftc -parse-as-library -D FIXTURES App/Core/*.swift Tests/MemoEval.swift -o "$work/MemoEval" && "$work/MemoEval" local
```

For the unsigned IPA build Release for `generic/platform=iOS` with `CODE_SIGNING_ALLOWED=NO`, then zip `Payload/Afterthought.app`. The one package dependency, FluidAudio, is pinned to 0.18.7 in the project. To sign for a device, put `DEVELOPMENT_TEAM = <your team ID>` (and optionally `GOOGLE_IOS_CLIENT_ID`) in `Config/Local.xcconfig`, which git ignores.

Use synthetic audio only for these tests. Long accepts a longer file for checkpoint testing. In Debug simulator builds the `AFTERTHOUGHT_FIXTURE_TRANSCRIPT` environment variable supplies a transcript for imports, when speech assets are unavailable. Setting `AFTERTHOUGHT_FIXTURE_INBOX=1` also equips a fresh simulator with an app-local Documents/Synthetic Inbox directory. Both switches are compiled out of Release.

[Backup format and recovery](BACKUP.md) · [Current status](STATUS.md) · [Agent instructions](AGENTS.md) · [Priorities](HANDOFF.md) · [Product](SPEC.md) · [Architecture](ARCHITECTURE.md) · [Gates](PLAN.md) · [Research](research/2026-12-12-technical-afterthought.md)

## License

[MIT](LICENSE).
