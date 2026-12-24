# Handoff decisions · 12 December 2026

Design targets only. See [implementation status and verification](STATUS.md) for current behavior.

The [0.4 backup decision](BACKUP.md) covers audio with no other copy: keep it until the owner removes it. Audio that Plaud or another source still has expires after seven days (owner decision, 24 December 2026). Device and live-account gates remain open.

This revision governs scope and automatic execution. Keep the [product vision](SPEC.md), [architecture](ARCHITECTURE.md) and [milestones](PLAN.md) together.

## One product, two initial outcomes

The first demo still proves delivery. Before calling the first personal version complete, prove recall too. From the same recording, select “I decided to apply Friday”, save a local note with timestamp and search it in Memo. Tap through to playback, correct Friday to Thursday, search again, then delete the source. Verify correction and deletion propagate. No model, TickTick account or second database required. With no integrations connected, recording, text notes, literal retrieval, evidence and review must remain useful. Never interpret a saved note as a command.

Use the same composer, source spans, review rows and operation history across tasks, notes and later memories. One case can run locally and one through TickTick. Defer generalized workflow languages, connector-specific screens, plugin runtimes and independent services until a second real use case needs them.

## Hands-free policy

**Superseded 19 December 2026.** Memo, its wake phrase and automatic rules were removed. Recordings only produce suggestions, and the owner approves each one. This section is kept as design history. Do not implement it.

Authority comes from an authenticated owner granting a narrow rule in advance. A phrase selects a rule. Speaker matching reduces errors but cannot prove intent or identity. Start review-only. Offer these choices separately per source and action.

| Input | Most permissive supported behavior |
|---|---|
| Deliberate authenticated Memo request or personal Shortcut | Automatically save a note, create a private task or prepare a local draft under an enabled rule. Require confirmation if another app can supply arbitrary input. |
| Enrolled owner on a specifically enabled, provenance-checked recorder | Experimental automatic private task creation under the constraints below. Off by default. |
| Ordinary conversation, other speakers, arbitrary files, historical imports, web, mail or MCP content | Suggest or retrieve only. No execution grant from content. |
| Send, share, invite, delete, spend, modify access or run an opaque workflow | Fresh owner confirmation for the exact effect, or unavailable. Never eligible for recorded automation. |

**Example rule** — “Hey Memo, add buy milk to TickTick tomorrow.” In authenticated settings choose phrase, recorder, fixed private list, date policy and a daily cap. Preview positives and negatives. Only enable after a dry run. Require a complete recent recording from a bound source with trustworthy capture time and stable ID, one clean enrolled speaker across phrase and request, clear direct imperative and explicit object. Resolve dates from speech time. Allow no date if configured. Ask about ambiguous deadlines, including “tonight” without a saved cutoff. No arbitrary list selection, URLs, assignees, shared lists, reminders, recurring actions or downstream automations. Pass only the task title and validated fields plus the disclosed verification reference.

Initial limits are one task per invocation, five per day and a 30-minute maximum age at dispatch. Reject overlap, quoted instructions, negation, later cancellation, weak transcription, stale or duplicate audio and suspected playback. Route uncertain cases to Activity. Recheck the grant, age and target immediately before sending. Use the same outbox and readback. Show “Created by rule” with source, Pause and Report mistake. Offer confirmed correction or removal. Never silently undo a remote write.

**Residual risk** — a replay or convincing imitation can pass voice matching. A recording ID identifies a file, not its speaker. Explain that someone could create a nuisance task. If the owner cannot accept that, use direct requests only. A Files export cannot establish recorder provenance. If Plaud cannot establish the necessary source binding, keep this mode disabled for Plaud. “Hey Memo” in a recording is retrospective. For time-critical requests prioritize an authenticated App Intent. System invocation and unlock requirements still apply.

**Release gate** — implement the direct route in phase 2. Simulate recorded rules there, then gate real use on phase 3 enrollment and phase 4 source validation. Run shadow mode with no effects for at least 30 intended requests across seven days, plus 200 adversarial negatives including actual replay and another speaker. Show every would-be action. Require zero unintended dispatch decisions, zero wrong fields, ≥90% automatic coverage of eligible commands and every remaining detected candidate visible. Report misses separately. If replay passes, disable that path. Recheck after model, enrollment or source changes. Regression tests cannot establish spoof resistance. Revoke immediately on a reported false execution pending retest.

## Scope and simplification audit

| Original aim | Decision and reason |
|---|---|
| Frequent automatic NotePin ingestion, button controls and hardware bookmarks | Files first. Authorized MCP or CLI later if untranscribed audio works. No guaranteed lock cadence, live wake word or original button remapping. Use verbal marks and clips. |
| Hands-free execution | Review during validation, then scoped automatic rules above. Ordinary commitments remain suggestions. Direct urgent capture moves ahead of desktop work. |
| General chat, evolving memory and configurable workflows | Composer and sourced notes first. Add conversational rules and model-backed chat next, then reviewed facts, semantic search, corrections, enrolled speakers and archive imports. Avoid building a speculative profile from noisy speech. |
| Universal integrations and external assistant access | Bring a read-only MCP trial into phase 2 after direct capture. Use [one client and an optional catalog](research/2026-12-12-technical-afterthought/connections.md). Broader Google scopes, writes and outbound MCP wait for privacy and verification tests. |
| Continuous background work and computer offload | Foreground and checkpoint recovery first. Use a single phone executor. Defer LAN pairing, desktop compute, automated polling and optional encrypted sync until measurements justify each. No always-on server dependency. |
| No API bills and existing subscriptions | Local default. Optional eligible ChatGPT and personal provider routes only under current terms. No shared subscription bridge. Budget metering grows with paid routes. |
| Audio retention and privacy | Seven days from the recording date (owner decision, 24 December 2026), adjustable from none to always. Audio recorded in Afterthought always stays. Local deletion and export first. Cloud reuse only when recoverable. Add Face ID before storing sensitive daily material. |
| Proactive research, journals, summaries, insights, commitments and generated audio highlights | Separate opt-ins after trustworthy recall. Preserve manual notes, search and clips. Avoid speculative spending and notification noise. |
| Other wearables, personal services and public distribution | Files and iPhone capture before device drivers. Apple, Notion, Obsidian, fitness and music via existing capabilities where feasible. Feather needs valid signing. Store distribution optional. Widgets, voice replies and flashcards remain low priority. |

**Build less.** Start with one SwiftUI target, system speech, GRDB and a small transactional operations table. Use stable source offsets, revisions, unique action IDs and persisted evidence now. Use one serial worker until real concurrency demands leases. Keep the crash tests. Apply the larger architecture incrementally. Reuse Apple frameworks, the official Swift MCP SDK and existing user-operated servers. Benchmark FluidAudio before adding another engine. No graph server, vector service, custom OAuth broker, generic policy language, multi-host coordinator or bundled automation platform. Keep the full implementation plan as gated options, not a launch checklist.
