# Architecture and operating rules

Design targets only. See [implementation status and verification](STATUS.md) for current behavior.

Read [handoff decisions](HANDOFF.md) first for scope, hands-free rules and connector priorities.

These are proposed decisions. [Evidence and alternatives](research/2026-12-12-technical-afterthought.md) distinguish platform guarantees from test gates.

**0.4 amendments.** [Backup and recovery](BACKUP.md) supersedes the retention and backup proposals below. System SQLite v2 adds a transactional change counter. WAL permits an independent streaming read transaction. Each sealed local snapshot is checked before replacement. Durable delivery state, immutable filenames or preallocated Drive IDs and readback separate a local save from an external receipt. Only the sealed copy is marked eligible for native device backup. Restore rebuilds search from typed records in an empty library. No connector grants, executable actions, credentials, voiceprints or audio are restored. The Windows helper is a passive independent archive. It never executes Memo actions.

Age alone never expires audio. Require a matching independent file and explicit confirmation to release the app copy after processing. Keep original filename, capture hint, digest, source label, timing and transcript. A manual byte-identical import can reattach playback. Background inbox checks cannot repopulate intentionally released copies.

**0.3 amendments.** The [audio inbox](research/NOTEPIN-INBOX.md) observes a single selected directory while active and rechecks on return. Fingerprints are metadata skip hints, SHA-256 protects content deduplication, and speech completion plus request discovery use separate durable checkpoints. A pending final scan resumes without decoding from EOF. No schema reset or version change. Existing v2 exports and historic stage strings are preserved.

Memo routes narrow owner requests locally. Off-device chat without sharing omits history, retrieval, profile, apps and tool definitions. Recording enrichment is independently opt-in. Generated suggestions do not enter memory retrieval until confirmed. Reviewed local memory and rule changes commit with the outbox result. External MCP tools require owner review of the exact request, even for server-declared reads. Their stored digest now covers title and annotations as well as schema, name and description. Older definitions require refresh and review. Approval is checked again against the advertised definition before dispatch. A generic response remains submitted, never verified. See [current evidence](STATUS.md).

**As built in 0.2.** Where the build differs from the targets below:

- System SQLite with versioned JSON rows, FTS5 and transactions instead of GRDB. No migration framework yet; schema changes are additive and checked at open.
- One package dependency, FluidAudio 0.18.7 (Apache-2.0), for optional speaker labelling. Its models download only when Voices is turned on.
- Connectors share one shape: the MCP client (Streamable HTTP, OAuth 2.1 with PKCE and dynamic registration), Apple Calendar and Reminders through EventKit, and the earlier TickTick adapter. Each tool carries a risk class and an owner permission; every write still passes the outbox.
- Calendar and Reminders writes embed a random marker in the notes field. Readback and reconciliation search for it, so a retry after an uncertain result finds the original instead of writing twice.
- Deterministic guards around model output live in `App/Core/Guards.swift` and are tested without a simulator: owner-spoken dates override model dates, only cited sources are kept, and approval text is written by the app.

## Start with a single native process

Use Swift 6 concurrency, SwiftUI, AVFoundation, Speech and a single SQLite database through [GRDB](https://github.com/groue/GRDB.swift) (MIT, pin a tested release). Explicit transactions, uniqueness, migrations, FTS5 and inspectable recovery favor SQLite here. No backend, event broker, graph database, third-party model runtime or plugin loader in the initial app. Keep boundaries as Swift protocols and value types within one app target. Use a database writer for state changes and actors for workers. UI observes persisted state. Never hold a transaction across network or inference.

```text
Files / device adapter → protected staged file → recording + coverage
    → local ASR → finalized turns → explicit scan → candidate + evidence
                                 ↘ optional speakers / claims / indexes
Authenticated chat / Shortcut ────────────────→ proposed operation
                                  policy + owner decision
                                           ↓
                            durable outbox → adapter → readback
                                           ↓
                             receipt / attention → Activity
```

A source advertises import, listing, fetch, bookmark, live and deletion capabilities separately. A speech engine accepts file ranges and returns final intervals and alternatives. An intelligence provider proposes typed data. A connector implements specific operations with validate, execute, reconcile and verify. No connector accepts arbitrary model-produced URLs or scripts.

## Minimal durable records

| Data | Key and invariant |
|---|---|
| Source and recording | Provider plus account plus external ID unique where known. Independent random recording ID, origin, digest, byte count, capture time/zone and confidence, duration, availability, protected file reference and retention. |
| Coverage and turn | Recording, engine/version, revision and sample range. Mark decoded, silence, failed, transcribed and command-scanned ranges separately. Store text, timing granularity, channel, alternatives where useful and speaker attribution. |
| Job | Unique stage, input revision, range and configuration digest. State, priority, attempts, next eligibility, dependency, lease owner/epoch/expiry, progress and sanitized error. |
| Candidate | Stable ID tied to original evidence span or authenticated request nonce. Preserve raw wording, normalized fields, source trust, ambiguity, policy revision, review and expiry. |
| Operation, attempt, receipt | Random operation ID, unique candidate plus action slot, immutable approved payload digest, connector account, grant version, target, replay policy, attempts, timestamps, provider ID and checked fields. |
| Later | Claim, evidence edge, correction, speaker consent, rule version, grants, cursor, budget reservation and derived index. See [memory contract](research/2026-12-12-technical-afterthought/memory.md). |

Use UTC instants plus IANA zone, local wall time and source precision. Preserve file timestamps only as hints. Use relative sample offsets for playback. Newly edited transcripts make new revisions. Reprocessing may revise an unsent candidate after invalidating approval. Link overlapping detections to the prior candidate and flag ambiguous matches. Never execute again because a transcript, extractor, rule or embedding changed. Byte-identical imports can reuse data. Re-encoded exports need duration, time and transcript overlap checks. Ask on uncertain collisions. Two deliberate same-title tasks may be distinct.

## Ingestion and scheduling

1. Copy through a bounded protected temporary file while hashing. Reject zero frames, unsupported containers, implausible sizes and broken decode. Check available space. Atomically rename, then commit recording plus first job. Reconcile stranded files and database rows on startup. A provider cursor advances only with durable discovery of every item in the page. Use overlapping windows and periodic backfill. Never infer absent hardware files from cloud silence.
2. Decode incrementally at the engine’s preferred format. Start with five-minute restart units, two-second overlap, pause-aware boundaries and smaller streaming buffers. Keep one heavy job active. Align repeated words using timestamps. Keep uncertain joins visible. Preserve silence offsets. Run unfiltered first and enable silence skipping only after recall comparisons. Group by session and long pauses with editable split and merge. A three-hour 16 kHz mono Int16 stream would be 345.6 MB expanded, so never materialize it all.
3. After each final turn, run cheap local phrase and imperative checks with adjacent context. Include custom aliases, “Tick Tick”, “Tic Tic”, implied pronouns and potential misrecognitions. Check negation, attribution, reported speech, conditional, already done and later retraction. Keep an unresolved explicit mention when parsing fails. Preview early, require sufficient adjacent context, and recheck on full-file completion. Later contradiction after execution prompts review, never an autonomous reversal. Offer “Missed a request?” on every transcript. Transcript coverage is measurable. Perfect instruction detection is not.
4. Prioritize direct requests, reconciliation and explicit candidates ahead of bulk transcription, speaker passes, claims or journal. Reserve service for older files to avoid starvation. Checkpoint final ranges with downstream jobs atomically. Claim jobs by conditional update with fencing epoch. On expiry discard stale outputs and requeue safe computation. Never reassign a possibly dispatched write as a fresh create. Bound progress stalls. Cancel cleanly and resubmit on foreground, connectivity, power and permitted [background events](research/2026-12-12-technical-afterthought/ios.md).
5. Show source states independently. “Last checked 2:15 pm · device contents unknown”, “Listed · waiting for audio”, “Imported · 12 of 47 min scanned”, “Needs repair”, “Scan finished · no request detected”. An optional owner-created expected recording stays pending until matched or dismissed. No fake fully synced state.

## Policy and reliable delivery

The model proposes. A deterministic policy decides whether a proposal is eligible. An authenticated owner authorizes a write directly or through a bounded prior grant. Apply the recorded-task exception in the handoff only after its release gates pass. Require local device authentication for shortcuts, never an arbitrary deep link. On iOS an unlocked device alone does not establish that the user intended a particular action. For a direct Shortcut accept typed parameters, require a deliberate run and explicit system confirmation when another app or automation could supply the input. Keep voice invocation distinct from authorization. If intent provenance or interactive confirmation is unavailable, stage for review. Never permit arbitrary tool selection by untrusted content. Treat quoted/pasted content in chat, OCR, transcripts, retrieval, web and tool output as data. Do not feed raw tool instructions into the control channel.

Store a versioned rule with trigger source, allowed operation, account/list, required fields, date policy, maximum frequency, approval mode and expiry. Preview a diff and dry run. Default to review. Allow private tasks and local drafts for trusted direct requests. Recorded rules support private tasks only under the handoff constraints. Sensitive writes require fresh authenticated confirmation bound to exact recipient, content, destination, account, operation ID and short expiry. Check active grant and invariants again immediately before dispatch. Reject model-made permission changes and changed payloads. Revoke by cancelling unsent work, invalidating grants and pausing affected jobs. In-flight writes may already exist.

**Dates.** Resolve relative phrases at utterance time, including offsets across midnight, using the verified zone then in effect. Keep the source phrase and distinguish explicit, user-default, proposed and unknown values. Require review on clock skew, DST gaps/folds, changed zones, stale imports, two candidate tasks or unresolved referents. An inferred date never becomes an explicit deadline. No invented reminders or project IDs.

| Transition | Durable behavior |
|---|---|
| Detected → review / suppressed / approved | Persist evidence and reason. Show high-signal uncertainty. Approval and creation of one outbox row are one transaction. |
| Ready → sending | Claim once, freeze payload, record attempt **before** I/O. Use an adapter with transparent replay disabled where controllable. No concurrent dispatch for one action. |
| Sending → checking | Persist provider ID immediately if present. An empty response, timeout, lost socket, ambiguous 5xx, process death or malformed success goes to reconciliation. |
| Checking → verified | Fetch the actual record through the bound account. Match ID or unique disclosed random marker, project, normalized title, all-day/date/zone and requested reminder fields. Store readback time and evidence. Record any later drift separately. |
| Checking → needs verification | No conclusive match, multiple matches, field mismatch or unverifiable account. Show candidate records, link manually, recheck or explicitly authorize a new attempt after a duplicate warning. A negative lookup never licenses automatic replay. |
| Blocked / rejected | Offline before send waits. Definitive authentication rejection pauses for reconnect. Validation or quota failure shows remediation. Changing account or material fields requires reapproval. Never silently drop or substitute a destination. |

For [TickTick](research/2026-12-12-technical-afterthought/connections.md), disclose a short random task-content reference with no personal data. If disabled or stripped, reconcile only by known ID or owner matching plus readback. Owner assertion alone is “Marked handled”, distinct from verified. Retry safe reads and proven pre-dispatch failures with jitter (5 s, 30 s, 2 min, 15 min, 1 h), respect Retry-After, then surface overdue work with manual retry. Flag a pending explicit request immediately when offline or blocked. After two minutes without verification, or within one hour of a proposed deadline, surface it at the top of Activity at the next execution opportunity. Offer a redacted scheduled local reminder for outstanding urgent requests, cancel it on resolution and phrase it as a request to check status. Intervals are eligibility times. Retry writes only on definitive non-acceptance under tested provider semantics or a documented idempotency key with the same payload within its lifetime. Redact receipts. Retain minimal replay protection through reimports. Cancellation after sending stops further writes and preserves reconciliation. Assume no distributed exactly-once guarantee.

## Intelligence and cost

Use [provider capabilities](research/2026-12-12-technical-afterthought/providers.md), including locale, schema, context, privacy class, spending category, cancellation and usage. Start with deterministic routing and offline speech. Add on-device Foundation Models for bounded extraction and chat. Offer a paired local model for longer synthesis. Escalate only when consent, sensitivity and budget permit. Explicit web research uses an enabled search provider or user-supplied URLs, sanitized queries, limited fetch count, timestamps and cited results. Never upload full recordings or history. No web access means disclose that limitation. No safety-refusal bypass.

Per feature configure allowed fallback order, time, requests, input/output tokens and daily/monthly spending limits. Defaults allow local computation only. Example small-model envelope is 2,500 input tokens including instructions, schema and up to 900 evidence tokens, plus 600 output, subject to runtime capacity. One compact candidate pass per changed context, optional second check for conflict. Compress history once, invalidate on correction. Meter model/time, billed and estimated tokens separately, price-table version, retries, cache savings, downloaded bytes and audio minutes. Reserve worst case atomically including concurrent calls, release unused funds on receipt. Unknown price or unbounded output cannot run under a hard spend cap. Keep uncertain charges reserved. Never spill from subscription to paid API. Outage leaves resumable enrichment and working local actions.

## Optional computer and interoperability

Start with one foreground LAN exchange. QR carries a pinned TLS server identity, address and expiring single-use challenge. Confirm device names on both ends, register a client key and require mutual authentication thereafter. Bonjour is discovery only. Use maintained TLS implementations, no plaintext listener or general certificate bypass. Limit to trusted interfaces. Declining LAN access leaves Files available. No relay or inbound public port.

Phone submits a versioned job manifest with input digest, allowed operation, engine, chunk hashes, expiry and privacy policy. Transfer resumable chunks. Worker returns signed results with coverage, digest and engine revision. Reject stale, oversized, duplicate or revoked jobs. Delete temporary content after acknowledgment or TTL. Handle desktop sleep by resuming or rerunning locally under the same job identity. For authorized watched sources the computer can stage files and results while the phone sleeps. **Only the primary phone writes external tasks.** This sacrifices unattended completion while locked. A future change of executor requires explicit handover, draining unresolved writes and retiring prior credentials.

Use [MCP](https://modelcontextprotocol.io/specification/latest/basic/authorization) as an optional adapter. Pin endpoint, protocol and tool schema. Reconsent on tool changes. Isolate untrusted responses, bound bytes/time, block arbitrary network destinations and token forwarding. For external assistants prefer a paired desktop stdio server with per-client, expiring access to selected confirmed memories. Expose search, scoped citation lookup and propose-task only. Default to live phone authorization, fail closed offline, no ambient transcript dump. Later remote Streamable HTTP needs user hosting, OAuth audience validation and revocation. No generic inference proxy or arbitrary writes. Independently verify any workflow’s final effect.

## Privacy and lifecycle

Protect audio, database, FTS, vectors, WAL, temporary files and exports. Exclude private stores from ordinary backups by default, explain device-loss risk and offer deliberate encrypted backups. Use Keychain for device-bound credentials, optional Face ID plus passcode fallback, app-switcher cover and generic lock-screen copy. No transcript in logs, analytics, crash breadcrumbs, URLs or clipboard by default. Never commit fixtures with real people. See [protection and signing](research/2026-12-12-technical-afterthought/ios.md).

Default to seven days of local audio after successful processing, with a visible expiry date at import. At 32 kbps a compressed stream uses about 14.4 MB/hour or 806 MB for eight hours per day over seven days. Measure actual file sizes and avoid duplicate full-resolution copies. Offer immediate, 30 days, custom and indefinite retention. Show estimated cost, pinned clips and any holds for incomplete scans or reviews. Never silently expire the only pending source. At a hard privacy cutoff delete as requested, label incomplete work and retain only approved metadata. For verified re-downloadable audio store a locator and short cache, never a bearer URL. Before purging distinguish “kept locally”, “available at provider” and “no replay”. Protect pending data from eviction. At capacity stop new intake visibly.

Exclude before processing, cancel running jobs and fence late results. Cascade deletion through text, embeddings, indexes, claims, linked summaries, history, clips, worker caches and synced copies. Report remote deletion still awaiting acknowledgment. Explain separate vendor data and existing tasks. Check [SQLite FTS deletion](https://www.sqlite.org/fts5.html#the_secure_delete_configuration_option), checkpoint WAL and test rebuilds. Avoid promising physical flash erasure. Keep only user-authorized independent facts and minimal non-content receipts. Full wipe removes credentials and replay markers too.

Provide versioned JSONL plus readable Markdown, timestamps/VTT, optional original audio, checksums and a manifest. Exclude secrets and biometric templates. Verify round trip. Restore with all writes disabled and unresolved items quarantined. Add optional user-controlled encrypted snapshot transfer before multi-device sync. Never sync a live SQLite file. Later sync records with stable IDs, revisions, tombstones, explicit conflict review and a single executor. No sync of credentials or active leases.
