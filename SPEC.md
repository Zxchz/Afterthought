# Afterthought · Product specification

Design targets only. See [implementation status and verification](STATUS.md) for current behavior.

Read [handoff decisions](HANDOFF.md) first for scope, hands-free rules and connector priorities.

Memo is a personal assistant for iPhone. The first promise is narrow. When you give Afterthought a recording, it shows what it heard, what it may have missed, what needs a decision and what actually happened. A recorded request can take hours to arrive. For urgent work use a direct entry point and check the receipt.

**Assumptions.** Start in English on iOS 26+ and the original Plaud NotePin. Apple Calendar and Reminders are the default destinations because they need no account beyond the phone; TickTick and other apps connect through their adapters or MCP when the owner chooses. No account with Afterthought, paid inference, permanent computer or developer server required. Third-party features depend on compatible devices, accounts, permissions and signing. The app must remain useful offline.

## The first experience

For the first release, open directly into Memo with a short explanation, **Import recording**, **Type a task** and **Try an example**. The bundled example is synthetic and cannot write. Check offline speech availability and explain any download only when needed. Show NotePin instructions in context. Finish the recording, open Plaud, connect, export MP3/WAV to Files and select it here. Confirm the recording can be processed and offer exclusion before indexing. Ask for recording time and zone only when they matter and are unknown. Do not infer them from the export date.

Let the user see a proposal before connecting any app. Connect through a dedicated secure sheet, show account label, destination, per-tool permissions, optional task reference and test result. Offer local saving separately. Keep status, export, privacy, pause and permissions accessible from a small native settings sheet even if chat is unavailable. Defer notifications, voice profiles, model selection, history and computer pairing. No permission wall.

## A day with Memo

**“I have an essay due tonight, add it to TickTick.”** On import, put an explicit candidate ahead of summaries. Show the quote, speaker uncertainty, timestamp with play control, proposed “Finish essay”, list and date. “Tonight” means the local date when spoken. Without a chosen evening cutoff, suggest that date and ask for a time or date-only confirmation. A chosen 9 pm preference is labeled “Your evening default”. Never claim it is a school deadline. Ask again if already past, zone ambiguous, multiple essays possible or a prior task may exist. After approval, replace the same row with “Queued offline”, “Checking TickTick” or “Verified in TickTick · 8:14 pm”. Show actual stored fields and an open/copy reference. “May already be in TickTick” offers Check again and Match existing. No automatic second create.

**“Whenever I ask you to add something to my to-do list…”** Chat drafts a readable rule. Show qualifying input, destination, date handling, automatic actions, exclusions and example matches including a negative. “When I ask directly, create a private task in School. Use dates I say. Ask me about missing deadlines. Review recordings first.” Allow editing, test against a sample, then explicit Save. Schedule and permissions are separate. A rule cannot connect an account or expand access by itself. Show history, pause and revert.

**“Memo, bookmark this.”** Find the utterance after transcription. Offer playback with adjustable handles around the preceding context. Allow manual bookmarks at any playhead. Show when audio will expire and pin the excerpt on request. The original NotePin has no supported highlight shortcut. Invocation aliases accelerate review after audio arrives. There is no live wake word.

**“I switched from running to cycling in May.”** Memo checks prior evidence, offers a dated update and preserves the previous preference for historical questions. For “That was my brother,” show affected statements and attribution before applying the correction. Show why Memo knows something, play the source if available and offer Edit, Forget and Exclude source.

## Interface

Use SwiftUI and system navigation. Three destinations suffice. In the first slice show only working surfaces.

| Destination | Primary interaction |
|---|---|
| Memo | Chat with a bottom composer, attachment control and direct capture. Keep the latest unresolved request one tap away. Inline previews for changes, compact citations beneath factual replies. Honest limited mode for tasks and search without a model. |
| Activity | Group Needs attention, Pending, Suggestions and collapsed Verified. Oldest urgent problem first. Show last source check, known missing files, unscanned minutes and interrupted jobs. Tapping opens evidence, attempts and one appropriate recovery action. |
| Library | Search recordings, claims, notes, ideas, goals and commitments. Date and speaker filters, exact quote toggle, audio scrubber, selectable timestamped transcript, correction history. Review memories individually by swipe or labeled buttons with Undo. |

Use a quiet near-black or system light canvas, system type with strong title/body hierarchy, native material only on navigation and controls, one accent for action, text plus symbol for state. Prefer aligned rows, whitespace and a single continuous chat surface. Avoid grids of metrics, decorative gradients, floating controls over transcripts and filler cards. Preserve scroll position through updates. Respect Dynamic Type, contrast, VoiceOver, Reduce Motion and touch targets of at least 44 pt. Screens must work one-handed with the keyboard open.

Memo speaks plainly, flags uncertainty and challenges a weak assumption with evidence. “You said tonight. It’s already Wednesday. Keep Tuesday or choose another date?” Skip cheerleading, repeated summaries and humor during errors. Distinguish “I heard”, “You confirmed” and “I verified”. A model never supplies the status text.

## Default boundaries

- **Authority.** Typed owner requests and deliberately invoked authenticated shortcuts can create private tasks or local drafts under an enabled rule. A preauthorized recorder may qualify for the limited task rule in the handoff. Arbitrary imported audio, ordinary conversation, pasted documents, web pages, connected data and assistant output only propose. No speaker, alias or model score authenticates a person. Sending, inviting, deleting, spending, sharing or changing permissions needs a fresh preview and approval. Unsupported actions remain disabled.
- **Attention.** Failures, incomplete scans, uncertain outcomes and time-sensitive approvals persist in Activity. Offer redacted local failure alerts when connecting. Completion alerts off. Suggestions stay quiet. No hidden daily work. Journals, summaries, weekly insights, highlights, recurring research, proactive reminders and each background source require individual switches, quiet hours and limits.
- **Privacy.** No third-party AI, telemetry, cloud mirror or biometric profile by default. Show a global pause, per-source exclusions, restricted time ranges and “Exclude this conversation”. Explain when to stop the recorder physically. Confirm participant consent and applicable recording rules. App controls cannot erase a vendor upload. Sensitive material can be restricted to local processing or excluded entirely.
- **Scope.** After reliable tasks, prioritize direct capture, trustworthy recall, consented speaker labels, optional faster ingestion and chat workflows. Then add calendar assistance, private notes, connected research and portable memory. Defer widgets, spoken replies, flashcards, niche services and elaborate dashboards.
