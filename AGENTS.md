# Instructions for the implementation agent

Read [handoff decisions](HANDOFF.md) first for scope, hands-free rules and connector priorities.

Implementation is authorized. Read [current status](STATUS.md) before changes. The product is **Afterthought** and the target recorder is the **original Plaud NotePin**. The assistant has no separate name and no wake phrase: Afterthought is a quiet observer that notices and suggests, and nothing said in a recording acts on its own. Keep these names consistent. Do not assume NotePin S or Note Pro features.

## First session after implementation is authorized

Read [the specification](SPEC.md), [architecture](ARCHITECTURE.md), [plan](PLAN.md) and [research decisions](research/2026-12-12-technical-afterthought.md). Follow the linked source studies at each gate. Treat platform terms, pricing, licenses and undocumented behavior as volatile. Recheck them before depending on them. If measurements invalidate a decision, record the evidence, revised choice and fallback.

Inspect the workspace and preserve unrelated work. Preserve the working vertical slice and advance independent milestones while physical gates remain open. Use an iOS 26+ SwiftUI app, Swift concurrency, system audio and speech, and a transactional SQLite outbox. Keep targets minimal. Pin dependencies, record compatible Xcode/SDK versions and maintain clean checkout build/test commands as soon as they exist. On the research Mac, Command Line Tools were selected globally. Per-command `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` found Xcode 27.1 without changing system settings.

The first test must reproduce a lost TickTick response after remote creation. The first demo must import a finished file, review a timestamped task, survive an offline restart and show an independently verified receipt. Read the [experiment fixtures](research/2026-12-12-technical-afterthought/experiments.md). Build deterministic service doubles before live access. If hardware or authorization is missing, finish independent tests and name the exact remaining gate.

## Invariants

- Keep secrets, signing material, account identifiers, recordings, biometric samples and private transcripts out of version control, logs, coding-agent prompts and diagnostics. Use synthetic fixtures. Memo may process only permitted excerpts under the configured privacy policy. Never request secrets in chat.
- Do not run live external writes, publish releases, change an account, upload private data or incur charges without specific authorization. Keep integration tests opt-in. Separate test and real destinations.
- Use supported APIs only. No private Plaud endpoints, session reuse, unsupported subscription workarounds, always-on background tricks or embedded shared OAuth secrets.
- Preserve the local path. Import, offline speech recognition, review, literal search and action recovery must work without a generative language model. No developer server. Keep remote processing and completion notifications off by default.
- All writes go through policy and the durable outbox. Voice matches, assistant text, imported media, documents, MCP metadata and retrieved memories never grant authority. Ambiguous dispatch means reconcile. Only readback means verified.
- Check accessibility, dark and light appearances, protected-data loss, deletion propagation, restart recovery and secret leakage with each relevant change. Maintain data migrations and export compatibility. Never erase a store to fix a migration.
- Keep changes small and testable. Report exactly what passed, what was simulated, what ran on physical hardware and what remains unknown. Update the plan with evidence before moving the release gate.
