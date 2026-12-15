# Original Plaud NotePin → Afterthought 0.3

For the 13 December storage policy review and matching-export workflow see [backup and recovery](../BACKUP.md). The following transfer decision was reviewed 12 December 2026. The automatic part starts when a finished file reaches a selected folder. There is no direct pairing in Afterthought and no promise of delivery while the phone is locked. The Mac experiment below is off. No Plaud account was used.

## Everyday setup

1. In Memo choose **Set up NotePin imports → Choose a folder**. Use a dedicated, initially empty folder. Existing files are eligible too. Choose On My iPhone for local storage or a private Files provider such as iCloud Drive if another device supplies recordings. The latter can upload audio and consume storage independently of Plaud.
2. Finish a recording and [connect in the Plaud app](https://support.plaud.ai/hc/en-us/articles/50841410865049-Transfer-Files). With automatic generation disabled, try [Export → Audio](https://support.plaud.ai/hc/en-us/articles/63429911054617-Export-transcripts-notes-and-audio-for-v4-0-x-or-later) before transcription. Save MP3 or WAV to the selected folder. The app can also import a single file from **+**.
3. Open Afterthought. It checks on return and observes folder changes while active. After a large transfer, wait for Files to finish downloading. Under **NotePin imports**, use **Check now** if no change appears. A waiting count means some audio isn't ready. If the folder is unavailable, verify access in Files and choose it again. Turn off **Automatic import** to pause.
4. Open the recording in Library and play a timestamp. Review any suggested tasks in Activity. Keep the original until satisfied with playback, timing and transcription. Disconnecting the folder leaves your library intact. Deleting a recording in Afterthought leaves external copies and tasks alone. Remove unwanted originals separately. A changed file can be picked up again.

[Sync while charging](https://support.plaud.ai/hc/en-us/articles/11681029415439-How-to-enable-Sync-to-cloud-while-charging-transfer) can move audio from an idle, charging NotePin on supported firmware to Plaud using configured 2.4 GHz Wi-Fi and cloud sync. This does not populate Files. Check retention, cloud consent and generation settings before enabling it. [Plaud MCP](https://support.plaud.ai/hc/en-us/articles/57751078986265-Plaud-MCP) and its [tool list](https://docs.plaud.ai/plaud-mcp-cli/mcp) describe access to cloud material. We have no assurance a fresh untranscribed recording is visible and downloadable without consuming minutes. Connecting Plaud in Apps does not start audio sync.

## Optional Mac experiment

The [CLI guide](https://support.plaud.ai/hc/en-us/articles/57751026815257-Plaud-CLI) and [commands](https://docs.plaud.ai/plaud-mcp-cli/cli) provide a possible route to the folder. The [user agreement](https://www.plaud.ai/pages/user-agreement) restricts unauthorized software and automated extraction. Confirm with Plaud that this specific personal workflow is permitted and get the exact approved storage hostname before any live pass. Recheck the terms and CLI release at that time. No schedule, login, credential handling by the iPhone app or account change was set up.

[The helper](../Tools/plaud_inbox.py) requires Python 3 on macOS and the official @plaud-ai/cli 0.3.19 on PATH. Package integrity and output formatting were inspected. The only executed integration is an [offline double](../Tests/PlaudInbox.py), runnable with `python3 -B Tests/PlaudInbox.py`. Live visibility, permissions, table formatting, storage host, media format and cloud folder performance remain open.

**Scope matters.** The helper can copy every newly visible personal workspace recording, including recordings from other devices and older recordings that become visible later. Use only if that scope is acceptable. Keep one account and one Mac per private, dedicated folder. Check the workspace and ensure prior uploads are settled before establishing a baseline. The baseline skips all currently listed recordings. It cannot protect against incomplete visibility. Keep the hidden .afterthought-plaud marker directory with the folder.

Only after the service and owner authorize this use, sign in through the official CLI outside Afterthought. Set INBOX to the private folder path and AUTHORIZED_HOST to the exact approved hostname without a scheme, path or token. Run the first command once. The second command performs one subsequent pass.

```sh
python3 Tools/plaud_inbox.py "$INBOX" --audio-host "$AUTHORIZED_HOST" --authorized-by-plaud --baseline
python3 Tools/plaud_inbox.py "$INBOX" --audio-host "$AUTHORIZED_HOST" --authorized-by-plaud
```

Each pass lists up to 20 pages of 50 rows. A full twentieth page, unrecognized table or duplicate identifier stops the scan. Up to ten new or deferred downloads are attempted. The helper checks HTTPS host, refuses redirects, requires a complete declared length up to 512 MiB, checks audio headers and runs afinfo before renaming the file. Hashed identifiers track completed files. Deferred transfers remain eligible on the next pass. Investigate repeated deferrals before scheduling anything. Protect the folder, CLI environment and account like the recordings themselves. Never paste signed URLs or CLI output into issue reports.

## What would qualify this for everyday automation

Use consented synthetic speech on an original NotePin. Record firmware, elapsed transfer time, duration, timestamp fidelity and transcription minutes before and after. Test one export with generation off first. Confirm that charging sync, if wanted, provides the unprocessed audio to the authorized interface. Compare a short recording and a long interrupted one. On the signed phone test first asset download, offline speech, provider eviction, revoked access, screen lock, pause, restart and duplicate handling. Require a single playable copy and one review per request. Check the [release gates](../PLAN.md) before changing any claims.

## Interaction and AI decisions

- [Apple feedback guidance](https://developer.apple.com/design/human-interface-guidelines/feedback) and [Microsoft human–AI interaction guidance](https://www.microsoft.com/en-us/research/blog/guidelines-for-human-ai-interaction-design/) informed the visible last check, inline correction review, source links and distinction between submitted and verified. A sample can be explored without granting permissions.
- [Context engineering](https://www.anthropic.com/research/effective-context-engineering-for-ai-agents) and [tool approvals](https://developers.openai.com/api/docs/guides/agents/guardrails-approvals) informed bounded evidence, local routing, explicit context sharing and exact request review. Neither model confidence nor server metadata can authorize a write.
- [Sign in with ChatGPT](https://developers.openai.com/siwc/quickstart) describes eligibility for plan access. We have no approved client, plan scope or [native callback](https://developers.openai.com/siwc/native-mobile) for this build. Keep provider keys separate from consumer sign-ins. A successful model listing checks configuration only. Recheck [Anthropic API versioning](https://platform.claude.com/docs/en/api/versioning) and each selected provider’s terms before live testing.
