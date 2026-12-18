# Production pass · progress

Brief: prompts/production-pass.md. Branch: production-pass. Re-read both after compaction.

## Done
- Baseline (18 Dec 01:14–01:18): Debug Simulator build passed with 0 warnings and 0 errors. All 20 README suites passed (RecallTests, ProximityTests, BriefTests, Recovery, Deterministic, Everyday, DriveRecovery, Conversations, RecordingSyncTests, PeopleLookup, MemoryScanTests, LibraryPerformance, SubscriptionAuth, CalendarSplit, Backup, Desktop, PlaudInbox, Benchmark, Ingestion, Long). Script: scratchpad baseline.sh, which runs the README commands.
- Baseline commit e4ac759 on branch production-pass, made after a secret scan.
- Four code-audit agents (memo, design, production, accessibility) write their findings to prompts/audit/*.json.

## Owner reports during the session (high priority)
- USER-01: People questions ask "Who is Sorry?", "Who is What?", "Who is Claude / ChatGPT / Alexa?". Cause: PeopleIndex.questions accepts NLTagger personalName tags. Common words that are capitalized at the start of a sentence, and assistant or product names, pass that check.
- USER-02: Faint background or gibberish speech, such as reels playing nearby, must not be treated as meaningful. Add per-line and per-recording clarity from speechConfidence, loudness relative to the loudest voice (Proximity) and a text coherence check. Exclude low-clarity lines from memory suggestions, people questions and briefs. Down-weight them in recall and label them in the UI.

## Surprises
- The Apple on-device FoundationModels model is available on this Mac (macOS 27.2.1), so the Memo eval can score real answers from the app's default model.

## Next (stopped here at the usage limit, 18 Dec)
- Tests/Fixtures/library.json is written: 5 recordings, 42 lines, memories, a note, a chat and a reminder. Still to do: a loader compiled only under DEBUG or FIXTURES (App/ is a synchronized group, so new files join the target automatically), plus the AFTERTHOUGHT_FIXTURE_LIBRARY env switch in Store.open.
- The four code-audit agents were stopped before they finished. Rerun them, using the prompts recorded in this log's history (areas: memo, design, production, accessibility), and check prompts/audit/ for any partial output.
- Eval plan: extract routing (localReply), retrieval (Store+Memo.retrieve/context) and the system prompt (Store+Chat.instructions) into Core. Then Tests/MemoEval.swift runs the real on-device model over the fixture, scoring routing, evidence recall, keywords, abstention and citations.
- Debug-only synthetic library fixture (Tests/Fixtures) for the Simulator walk and the eval.
- Simulator walk agent. Then a verifier agent, then merging everything into prompts/backlog.json.
- Memo eval harness, with a baseline score taken before any behaviour change.
- Memory import feature.
