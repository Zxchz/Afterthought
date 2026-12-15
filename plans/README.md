# Afterthought performance and interface fixes

Source brief (private) · December 14, 2026

## Handoff for the next agent

**Implemented 14 December 2026** in priority order. See the top of [STATUS.md](../STATUS.md) for what passed and what remains unverified. Physical-device measurement on the iPhone 15 Pro is still pending. Read [HANDOFF.md](../HANDOFF.md), [STATUS.md](../STATUS.md) and [AGENTS.md](../AGENTS.md) first. Follow the order below with the [technical audit](technical-audit.md). Use synthetic data only. Reserve tests for the verification phase or delegate them to a lower-cost model. No live service writes or private recordings. No Git revision was available for this snapshot. Check source locations before editing.

## Goal

**Make Afterthought fast to open and navigate with a full library.** On an iPhone 15 Pro, lag continues across the app after transcription finishes. Everyday use comes first. The same screens should stay responsive during imports.

# In scope

- Address launch, return from other apps, navigation, scrolling and search with a finished library.

- **Continue imports whenever possible.** When you switch apps, keep downloading and transcribing the batch you started while iOS permits. Show progress without exposing recording names. If iOS interrupts work or protected files become unavailable, save progress and resume automatically when the app can safely run again. A batch you pause or cancel stays stopped.

- Fix the clipped Home menu button and interrupted drawer transitions. Simplify repeated review cards and Settings copy. Preserve clear approval, privacy and retention information.

- Preserve recordings, offline access and privacy. Save testing and implementation for later.

# Recommended order

1. **Measure launch and fix drawer interaction.** Compare first usable Home and first tap with a finished library and during import. Check interrupted swipes, menu presses and selecting Settings. The drawer must settle fully and return touch control to the visible screen.

2. **Stop rereading the library.** Move database reads and decoding off the main thread. Reuse unchanged data on return and update only committed changes. Preserve Shortcuts, backups and action recovery.

3. **Simplify screen updates.** Prepare Home’s four recent conversations, drawer counts and Library rows once per relevant change. Cancel stale searches and isolate progress updates from navigation.

4. **Separate saving from transcription.** Secure each recording first. Track downloads, transcription and optional summaries separately. Tie the batch to one background task. Recover from the last saved checkpoint, even if you reopen the app days later.

5. **Polish Home and Settings.** Replace repeated empty request cards with a compact review count linking to Activity. Keep individual evidence and approvals there. Use one progress line and keep pause controls reachable.

# How we’ll judge it

Proposed targets include visible tap feedback within 100 ms, no whole-library reads on an unchanged return and no missing or duplicate work after interruption. Verify on the iPhone 15 Pro with synthetic data, large text, both appearances and Reduce Motion. These targets have not been tested.

# Open questions

No open product decisions. The four iPhone screenshots identify the visual issues. Profiling is still needed to distinguish blocked taps from slow rendering.

[Detailed technical audit and verification steps](technical-audit.md)

