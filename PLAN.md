# Implementation order and release gates

**14 December 2026 · Automatic NotePin ingestion is required.** [Live verification](research/NOTEPIN-LIVE.md) supersedes manual export as an acceptance criterion. Official CLI and hosted MCP original audio retrieval passed on existing recordings. The Swift Mac harness verified CAF import and a stable digest after restart. The release gate stays open pending fresh recordings, unchanged minutes, automatic delivery, duplicate suppression, interruption and offline catch-up on real hardware.

Design targets only. See [implementation status and verification](STATUS.md) for current behavior.

Read [handoff decisions](HANDOFF.md) first for scope, hands-free rules and connector priorities.

**Evidence, 13 December 2026 (0.4).** [Verification](STATUS.md) and [format, decisions and recovery](BACKUP.md). The Gate 5 portability subset now has encrypted snapshots, historical v2 import, replay quarantine, a simulator reinstall drill and independent desktop decoding. Gate 1 remains open. Verify fresh signed installs and upgrades, native backup under real storage pressure, restore from outside the app, Drive OAuth and remote checksum, Windows sign-in and sleep recovery, and original NotePin export fidelity. Test real multi-year sizes before relying on foreground launch time or memory usage. No release gate advanced.

**Evidence, 12 December 2026 (0.3).** [Evaluation report](STATUS.md) and [transfer decision](research/NOTEPIN-INBOX.md). The iOS 26.5 simulator observed a foreground folder arrival and content duplicate, timestamp navigation, confirmed correction and local reminder readback. The CLI path passed only synthetic tests. Gate 4 still needs authorization and original hardware. Recorded automatic dispatch is disabled. No release gate advanced.

**Evidence, 12 December 2026 (0.2).** Simulator and Mac only; see [STATUS](STATUS.md). Gate 1’s recovery cases and offline speech path pass on the Mac; gate 2’s parsing and rule-gate negatives pass as unit tests, not as the 100/200 spoken-request study. No gate is closed: each still needs the phone, the NotePin or a live destination named in its row.

Build one vertical slice at a time. Each gate below is a **proposed acceptance target**, not a measured capability. Collect results by device, OS, firmware, model revision, app build, account tier and network. Record failures, denominators, exclusions and recovery actions. A missing device or grant keeps its gate open. Continue independent fixture work. No real writes, recordings of others or account changes without owner approval.

**Evidence, 14 December 2026 (0.4 refinement).** Mac and simulator only, synthetic audio. Conversation segmentation, people, speaker correction and memory attribution were added and tested (`Tests/Conversations.swift`). Apple speech stays the default after a synthetic comparison with Parakeet ([evidence](research/TRANSCRIPTION.md)). The real-recording engine comparison and the gate 3 speaker study are still open. No gate advanced.

## 0 · Resolve the dependencies first

**First working session.** Read [AGENTS.md](AGENTS.md). Start a short decision log and a synthetic test corpus using the [Mac failures](research/2026-12-12-technical-afterthought/experiments.md). Before designing a dashboard, establish these three facts.

| Probe | Method and pass condition | If blocked |
|---|---|---|
| Personal installation | Follow [signing preflight](research/2026-12-12-technical-afterthought/ios.md). Verify authorized profile lifetime exceeds seven days, capabilities, launch, relaunch and upgrade preserving a Keychain item and database row on the actual phone. | Simulator for UI and deterministic tests. No claim of durable installation. |
| Audio without vendor AI | Owner exports a stopped original NotePin recording to Files with generation disabled. Record import format, time metadata and duration. Install speech assets if needed. In airplane mode transcribe, seek and replay the essay phrase. Verify zero Plaud minutes used. | Try the other playable export format and local fallback engine. Maintain a manual source-time field. |
| TickTick personal write | Check API Token availability on the intended plan. With permission create one marked test task in a private test list. Read by ID, compare fields, inspect web and phone, query marker independently, record expiry/revocation behavior. Do not auto-delete. | Use a fake adapter plus explicit local drafts. Evaluate official MCP or personal confidential OAuth only with equal readback. Keep external delivery unverified. |

Run the [locked NotePin matrix](research/2026-12-12-technical-afterthought/plaud.md) as early as hardware allows. Do not delay Files import to solve unattended sync. No automated Plaud access until authorized. Record direct TickTick Siri latency and number of interactions as the urgent-task baseline.

## 1 · Ship the smallest useful personal loop

Build in this order. First create a single iOS app target and tests, database migration, typed operation states and deterministic fake TickTick service. Then add the protected Files picker, recording detail, offline transcription, timestamped playback and explicit-cue scanner. Connect a review sheet, private-list selection, personal token storage, persisted outbox, readback and Activity. Add text entry through the same pipeline. Provide pause, discard, local deletion and basic export from day one. No cloud model, diarization, chat history, CLI or custom design system required.

**Demonstration.** Import “I have an essay due tonight, add it to TickTick”. Show the correct excerpt or an explicit near miss. Confirm date and list. Go offline, approve, force quit and relaunch. Restore the network. Independently see exactly one correctly dated task and a matching readback. Import the same file again. No additional task. Correct the transcript. No additional task. Repeat with a delayed response and show the check state before verification.

**Exit tests**

- Run 20 short synthetic/consented clips including split sentences, false starts, “already added”, negation, quote, two speakers, silence, bad audio, cancellation and missing timezone. All canonical positive fixtures must surface an actionable or uncertain row. No unapproved writes. Preserve a recovery path for misheard commands. A user must be able to select any transcript span, edit it and create a proposal manually. Every accepted file has complete coverage or an explicit unresolved range.
- Reproduce all [45 recovery cases](research/2026-12-12-technical-afterthought/experiments.md) in Swift, then add two concurrent claimants, 401, 403, 429, ambiguous 5xx, mismatched date, expired approval, revoked access, disk full and corrupted input. Require zero false successes, zero automatic reposts after uncertain dispatch, zero stranded invisible jobs. Verify actual transport retries with a local mock HTTP service.
- With permission, repeat five uniquely labeled live test tasks including timed and date-only. Require five independent matches and no duplicates. Confirm full-list behavior using fixtures. Reinstall or restore must never drain old writes automatically. Inspect logs, backups and network for leaked text or credentials. Speech and scanning work with all generative language models disabled.

Also pass the local note, source navigation, correction and deletion test in the handoff.

**Stop here for first personal use** only after the live checks pass. For a blocked dependency ship an explicitly labeled offline preview. Never present the fake service as live.

## 2 · Make direct requests faster and safer

Extend the Memo composer with conversational rules, authenticated “Add task with Memo” App Intent, optional user-started iPhone capture, editable invocation, local structured extraction and rule previews. Ensure typed tasks still work when Apple Intelligence is unavailable. Add local failure notices, quiet hours, accessibility and date/time edge cases before expanding connectors.

After direct capture, run the read-only MCP catalog trial in the connector study and simulate the recorded-task policy. Do not block direct capture on either experiment.

Test at least 100 held-out spoken requests and 200 difficult negatives, including playback, jokes, hostile content, other voices, stale imports, ambiguous dates and retractions. Report candidate recall, false review prompts per audio hour, exact slot accuracy and deadline errors separately. Target ≥98% surfaced positives, ≤1 nuisance review per clean conversation hour across ten hours, zero unauthorized writes and zero silently wrong dates on auto-created tasks. Include misses in the report. A candidate requiring clarification counts toward recall only. Disable automation for unvalidated patterns.

For ten short foreground trials on the target phone with assets ready, target p95 ≤10 seconds from a 30-second file becoming readable to a proposal, and ≤10 seconds approval-to-verification on a healthy network. Separate network, queue and human delays. Compare to direct TickTick Siri on matched phrases. Verify locked, unlocked, denied and offline Shortcuts. Require truthful status every time. Test largest accessibility text, VoiceOver navigation, reduced motion, light/dark, one-handed recovery and keyboard overlap. No clipped controls or color-only states.

## 3 · Prove long recordings and reliable recall

Compare [Apple and FluidAudio](research/2026-12-12-technical-afterthought/speech.md) before adding a second runtime. Run the matched 60/180-minute field protocol, interruption at every checkpoint, calls, heat, low power, lock, expired background time and missing assets. Track wall time separately from active compute. Initial budgets on target phone are active processing ≤0.5× audio duration, peak app footprint ≤500 MiB, no termination, ≤3 percentage points incremental battery per processed hour over matched controls, and p95 cited seek error ≤2 s. Record repeated power traces and whole-device effects. Any coverage loss blocks release. If budgets fail, prefer charging, shorter units or optional desktop. Report disabled features. Measure a second matched eight-hour idle run with zero imports, screen off and no integrations. Target no periodic CPU wake loop and ≤1 percentage point incremental discharge. Repeat before drawing conclusions from coarse battery readings.

Add literal search, correction and bookmarks before semantic retrieval. Then implement [reviewed claims](research/2026-12-12-technical-afterthought/memory.md), conversational correction and cited answers. Benchmark at 10,000 claims and 100,000 turns. Target local p95 retrieval ≤500 ms, excluding generation. Require all literal fixtures including punctuation and across-boundary quotes. With blinded labels on ≥200 statements, ≥100 answerable questions and ≥50 unanswerable questions, target ≥95% supported candidates, ≥80% recall of explicit durable facts, ≥90% evidence recall at six results, ≥95% correct abstention and zero fabricated citations, deleted leaks or incorrect current answers on correction fixtures. Compare lexical, semantic and fused retrieval at equal budgets. Require ≥70% median input-token reduction over feasible full-history questions with no drop in grounded answer accuracy. Count indexing and correction costs separately.

Speaker labeling is a separate switch. Score overlap-inclusive diarization on ≥10 representative conversations, target ≤25% error. Calibrate wearer and consented recurring voices on separate days from testing. Report false matches, misses and unknown rate. Target zero false named matches in ≥300 held-out impostor trials and ≥80% genuine acceptance over ≥100 trials across environments. Report speaker diversity and uncertainty. Never equate this with identity authentication. Keep anonymous/manual labels when the gate fails.

## 4 · Reduce manual transfer and phone work

Try user-exported folder ingestion and local paired compute first. Compare end-to-end phone time, energy and transfer cost over 20 files. Require byte-identical accepted inputs, recovery from worker sleep, duplicate results, credential revocation, changed TLS identity and partial uploads. No duplicate proposals or retained worker content past expiry. Keep optional only if it materially reduces measured energy or enables otherwise unsupported processing.

If Plaud authorization and untranscribed access are established, test direct read-only MCP first for phone simplicity and CLI for unattended desktop staging. Measure stop → vendor transfer → cloud → first decodable file → scan → approval → verified. For each condition publish on-time fraction, median, range and number never seen. Collect ≥30 trials per advertised condition before reporting p95, including misses separately. Require complete eventual reconciliation after intervention, no unauthorized downloads and zero vendor transcription consumption. Keep latency language conditional even if all pass. Retain the manual fallback.

## 5 · Expand one capability at a time

| Feature order | Release test |
|---|---|
| Optional local desktop model, eligible ChatGPT, then explicitly enabled paid routes | Verify current terms, callback, revocation, cancellation and completed response. Run 100 concurrent budget simulations including timeouts. No overspend beyond reserved limits, privacy escalation, paid fallback or ASR blockage. |
| Calendar reads, selected Drive files, local drafts, then authorized Gmail | Test scope denial, stale cursor reset, incremental deletion, malicious events and disconnected accounts. No out-of-scope results. No send endpoint reachable by a draft action. |
| Expanded MCP support, reviewed web research, scoped desktop MCP server and personal workflow adapters | Connect one real supported client and a mock hostile server. Verify denied scopes, changed tools, replayed approval, revocation, no shell access, bounded results and primary-system receipts. No network research until requested or enabled. |
| Historical imports, journals, summaries, suggested commitments and highlights | Dry-run repeated exports with duplicates and malformed archives. Import twice without duplication, no executable history, no passive model requests when disabled, every factual item linked and removable. |
| Optional sync and public source release | Round-trip versioned export, restore, offline edits, conflicting corrections, device loss, late deletes and worker purge. No resurrected data or runnable restored actions. Clean build from documented prerequisites. Review license, model notices, privacy manifest, dependency locks, signing instructions and secret scan. |

Later evaluate Omi and Bee, Obsidian Markdown export, selected Notion pages, read-only health or music context with separate consent. Reuse the same grant, minimization, revocation and evidence tests. No feature ships merely because a connector exists.
