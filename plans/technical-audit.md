# What slows Afterthought down and how to verify it

Source brief (private) · December 14, 2026

Afterthought 0.4 source review and four iPhone 15 Pro screenshots, December 14, 2026. Paths start in App/. The screenshots show visual states, not freeze duration or cause. No builds, tests or phone traces.

# Why a finished library can still lag

**1. Opening and returning.** Views/Root.swift lines 39–79 calls start on launch, activation and unlock. Support/Store.swift lines 6, 91–156 synchronously loads eight groups of records on the main actor, which also handles taps. Core/Core.swift lines 246–262 reads and decodes each entry, including transcript lines. Even an unchanged library pays this cost. The database permits up to four seconds of busy waiting, which is a risk under contention, not evidence of a four-second freeze.

Merge overlapping starts. Keep authentication, privacy cover and restore checks first. Load only what Home needs for an accurate first screen. Preserve the existing-library check so that setup never flashes. Defer optional scans until the app accepts input. On return, skip unchanged reads while checking for writes from Shortcuts.swift lines 20–21 and 43–57. Compare [SQLite data_version](https://sqlite.org/pragma.html#pragma_data_version) only on the same open connection. Track local writes separately and refresh on restore, reconnect or conflict.

**2. Home and navigation.** Views/MemoView.swift lines 248–253 sorts every topic for four results. Each comparison searches the entry array for dates via Support/Store+People.swift lines 52–55 and Store.swift line 268. The same view reads scan progress at lines 310–317. Views/Drawer.swift lines 24–32 computes counts and sorts chats while the drawer remains mounted.

Prepare dates by recording ID and the four newest conversations once per relevant change. Publish ready-to-display counts and recent items. Isolate progress in a small view. A progress tick or swipe should never recalculate the library. [Apple’s SwiftUI performance guide](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance) explains how to trace slow and overly frequent updates.

**3. Storage and search.** Support/Store.swift lines 177–185 and 479–490 reread all entries after a five-minute speech checkpoint. Support/Store+People.swift lines 24–45 recomputes people for vocabulary. Views/Library.swift lines 13–107 searches inside the view, repeats matching and conditionally adds topic rows. Views/Components.swift lines 234–253 collects transcript lines for speaker counts.

Give each SQLite handle a single owner off the main actor. Keep transactions synchronous within that owner. Return committed changes with correct revisions, removals and order. Reuse the incremental update pattern in Support/Store+Memo.swift lines 263–278. Keep a recovery reload for conflicts. [Swift concurrency](https://developer.apple.com/videos/play/wwdc2025/268/) requires explicit isolation for heavy work. Merely wrapping it in Task can keep it on the main actor.

Build a single ordered list with stable IDs for days and individual rows. Query once per search, cancel outdated work, and keep offline substring matches and timestamps. Group speakers and topics by recording. Refresh People’s existing search index only for relevant changes. [Apple’s list guidance](https://developer.apple.com/videos/play/wwdc2023/10160/) explains why a variable number of rows per element is costly.

**Schema decision.** The current items table stores JSON blobs. Moving decoding off the main actor can still delay useful content. If cold launch remains slow, add a small rebuildable SQLite table for Home and list metadata, maintained in the same transaction. Check the cost of removing search rows by unindexed ID before changing the index (Core/Core.swift lines 195, 360–379). Preserve existing backups, revisions, correction and deletion propagation.

# Why imports can appear stuck

Support/Store+Plaud.swift lines 48–68 waits for ingest, which awaits transcription and further work before returning (Support/Store.swift lines 427–432, 509–534). The next download can wait for optional summaries. Stopping the folder watcher also changes the token used to validate a Plaud copy (Store+Inbox.swift lines 50–59 and Store.swift lines 400–408).

Record the local file and source fingerprint together after verifying the protected copy. Keep independent cancellation for folder and Plaud imports. Separate saved, transcribing and organizing states. Use one bounded worker, preserve atomic five-minute checkpoints and keep historical imports review-only. Keep user cancellation distinct from a system pause. Reconcile interrupted copies and pending work without duplicate recordings, suggestions or remote actions.

**Continue when possible.** Support/Store.swift lines 677–701 discards submission errors and clears a reference on expiry without stopping the worker. Lines 502–506 limit automatic resume to processing items created within a day. Replace this age check for interrupted, user-started imports with saved batch state. Keep expiration checks for any remote actions separate.

| Situation | Planned behavior |
| --- | --- |
| Start an import and switch apps | Use one [iOS continued processing task](https://developer.apple.com/videos/play/wwdc2025/227/) per explicit batch. Report committed progress without private names. If iOS queues the request, do not start a second worker. If submission fails, continue while active and make the limitation visible. |
| App lock or loss of [protected audio](https://developer.apple.com/documentation/foundation/fileprotectiontype/complete) | Stop protected work, discard uncommitted results and retain the last safe checkpoint. Resume when the app can run and access is restored. |
| iOS interrupts work | Stop promptly on expiry and finish the task once. Resume known interruptions from the last saved stage when eligible. Reacquire an authorized download link if necessary. |
| Pause, cancel or force-quit | Honor explicit stops. Never promise progress after force-quit. On reopening, reconcile saved files and unfinished stages. Offer Resume if intent is unclear. |
| Automatic Plaud checks | Keep automatic discovery separate from a batch the user started. Never use continued processing to keep polling indefinitely. |

# Interface audit

**Phone evidence.** Screenshot 1 shows a flat cut across the enlarged menu background and two large untitled requests. Check Views/MemoView.swift lines 56–75 and the unconditional navigation mask at Views/Root.swift line 156. Compare with the mask disabled when closed. Keep the native button and verify its full pressed outline. Views/Components.swift line 69 substitutes a title when text is empty. Trace empty suggestions separately and require a meaningful title before approval.

**Drawer reproduction.** Screenshot 2 shows Settings behind the open drawer with a thin seam. Screenshot 3 shows an intermediate offset over Home during speaker identification. Check whether the route changes before the drawer finishes closing (Root.swift lines 137–145). Coordinate those transitions, reset canceled gestures, and confirm the next tap works. Test during processing and idle. Screenshot 4 is the scrolled Settings reference. Verify back navigation and toolbar edges without assuming the row symbols are clipped.

| Priority · location | Before | After | Why |
| --- | --- | --- | --- |
| High · Views/Root.swift 126–186 | A partial drawer drag disables taps. Only a completed gesture or close resets the offset. | Use transient [gesture state](https://developer.apple.com/documentation/swiftui/adding-interactivity-with-gestures). Preserve projected velocity and the existing 280 ms panel spring. | A canceled swipe could mimic a freeze. Check this independently from CPU stalls. |
| High · Views/Settings.swift 403–428 | The entire Plaud section disables during a batch, including Stop. A long paragraph explains the workflow. | Keep Pause and Stop reachable. Show one progress line and put setup details behind disclosure. Keep cost and permission warnings visible when deciding. | The user can tell what is happening and stay in control. |
| High · Views/Drawer.swift 60–86, Settings.swift 130–146, Memory.swift 169–180 | Fixed symbol widths, single-line values and crowded actions risk clipping. | Size icons with text, stack values and wrap controls when needed. Allow at least 44 pt touch areas. | Verify against the phone and [Dynamic Type guidance](https://developer.apple.com/design/human-interface-guidelines/typography). |
| High · Views/Library.swift 13–21, 87–91 | Filtering to one matching conversation can hide its row. | Show the single match and open its passage. | A valid result should remain visible. |
| High · Views/Library.swift 444–448, 596–599 | The app can say Saved to memory when saving returns nil. | Confirm locally only on success. Explain failure on the same screen. | Avoid a misleading confirmation. |
| Medium · Views/Library.swift 168–186, 533–555 | Dragging the slider can start paused audio while a timer also moves the thumb. | Preview locally, seek on release, preserve play state and keep explicit playback links working. | The thumb should follow the finger. |
| Medium · Views/Automations.swift 192–216, Design/Theme.swift 94–117, 204–207 | Activity animates the stack. Some buttons lose pressed feedback with Reduce Motion. | Keep surrounding rows still. Use a local tint change for presses and the existing 150 ms press timing. | Preserve feedback as motion decreases. |
| Low · Views/Intro.swift 153–163, 712–720 | Setup stretches progress and scales a checkmark from 25%. | Use the existing 200 ms fade under Reduce Motion. Keep expressive setup separate from everyday navigation. | Setup rarely runs for existing users. |

**Two feedback opportunities.** Fade in a local save confirmation where the action occurred. Change the import status in place when a batch pauses or resumes. Use the existing 200 ms fade, skip movement and never delay interaction.

# Verification for a later session

1. Compare the same Release build on an iPhone 15 Pro with small and large synthetic libraries, first idle and then processing. Record first frame separately from first usable Home, warm return, menu response, Library scroll, typing, People and playback. Use [App Launch](https://developer.apple.com/documentation/xcode/reducing-your-app-s-launch-time), Time Profiler, Hangs, SwiftUI and Hitches. Capture counts and timings only.

2. Track median and slowest launch across repeated runs, and the 95th percentile for repeated taps. Target visible feedback within 100 ms and about 5 ms of main-thread work per moving frame where possible, following [Apple’s responsiveness guidance](https://developer.apple.com/documentation/xcode/improving-app-responsiveness/). Compare memory, energy and import throughput. Reject regressions that simply move the delay to the first tap.

3. Require zero whole-library reloads on unchanged returns or ordinary checkpoints. Check external Shortcut edits, corrections, deletion, backup restore, old jobs and interrupted writes. Use deterministic doubles for network loss and ambiguous delivery. Check for zero duplicate effects.

4. Interrupt swipes and imports. Switch apps, lock, unlock, cancel, force-quit and relaunch separately. Check large text, VoiceOver, Reduce Motion, both appearances and compact screens. Review problematic transitions in slow motion. Keep tests synthetic and defer live accounts and physical-device sign-off.

