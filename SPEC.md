# Afterthought · Product specification

Design targets only. See [implementation status and verification](STATUS.md) for current behavior.

Read [handoff decisions](HANDOFF.md) first for scope and connector priorities. Its hands-free policy is superseded: there is no wake phrase, hands-free mode or automatic rule.

Afterthought is where you look on iPhone when you half-remember something someone said. It may also show one find worth a few seconds; usually it shows none. [Direction](prompts/direction.md) sets the role. The assistant has no name of its own. A recording can take hours to arrive, so for urgent work use a direct entry point and check the receipt.

**Assumptions.** Start in English on iOS 26+ and the original Plaud NotePin. Apple Calendar and Reminders are the default destinations because they need no account beyond the phone; TickTick and other apps connect through their adapters or MCP when the owner chooses. No account with Afterthought, paid inference, permanent computer or developer server required. Third-party features depend on compatible devices, accounts, permissions and signing. The app must remain useful offline.

## The first experience

A short, mostly skippable introduction leads to one screen: a field to search or ask, at most one find, and recordings by day. Recordings arrive from Plaud (official MCP), a chosen folder, Files or recording on the iPhone. Confirm participant consent. Do not infer recording time from an export date.

Connect through a dedicated sheet. Apart from Plaud, the connections offered are Apple Calendar and Reminders, Google Calendar and TickTick. People and voices, AI model, Calendar and Reminders, Questions, Things you told it, History and Backups are in Settings. Connections made in an earlier version keep working under Settings > Other apps; new ones can't be added.

## Examples

**“I have an essay due tonight.”** Recordings only produce suggestions. A date still ahead, something clearly asked of you, something you said you'd do or a reminder you spoke may appear as the find. Rules choose it without a model. A model the owner has allowed to read new recordings may only pick among the candidates the rules found. At most one find appears a day, one that is ignored leaves after it has appeared on three days, and dismissing one is permanent. Nothing is written until you tap Remind me and approve the reminder. “Tonight” means the local date when spoken. Never claim it is a school deadline. The request then shows its real state; “Verified” appears only after readback. An approval given offline stands for 24 hours. A lost reply stays “needs verification” with no automatic second create.

**Answers.** Each answer shows the moments it came from. Without a model, it quotes the moments heard. A model's reply is checked against that evidence.

**Bookmarks.** Any transcript line can be bookmarked.

**“I switched from running to cycling in May.”** Afterthought remembers what you tell it. It does not suggest new memories or quiz you about people. “Things you told it” in Settings lets you review and forget them.

## Interface

Use SwiftUI and system navigation. There is one first screen; everything else is in Settings or opens from where it is mentioned. There is no drawer, tab bar, briefing, daily digest or badge.

Use a quiet near-black or system light canvas, system type with strong title/body hierarchy, native material only on navigation and controls, one accent for action, text plus symbol for state. Prefer aligned rows and whitespace. Avoid grids of metrics, decorative gradients, floating controls over transcripts and filler cards. Preserve scroll position through updates. Respect Dynamic Type, contrast, VoiceOver, Reduce Motion and touch targets of at least 44 pt. Screens must work one-handed with the keyboard open.

Afterthought speaks plainly, flags uncertainty and challenges a weak assumption with evidence. “You said tonight. It’s already Wednesday. Keep Tuesday or choose another date?” Skip cheerleading, repeated summaries and humor during errors. Distinguish “I heard”, “You confirmed” and “I verified”. A model never supplies the status text.

## Default boundaries

- **Authority.** Recordings, pasted documents, web pages, connected data and assistant output only propose. No speaker or model score authenticates a person. Every external write needs the owner's approval of what will be sent. There are no automatic rules.
- **Attention.** A failed or unconfirmed request shows on the first screen and in History. No daily digest, briefing, follow-up list or suggested questions. Completion notifications stay off.
- **Privacy.** No third-party AI, telemetry, cloud mirror or biometric profile by default. A recording can be ignored or deleted from its menu. A global pause, per-source exclusions and restricted time ranges are not built. Explain when to stop the recorder physically. Confirm participant consent and applicable recording rules. App controls cannot erase a vendor upload. Sensitive material can be restricted to local processing or excluded entirely.
- **Scope.** After reliable tasks, prioritize direct capture, trustworthy recall, consented speaker labels, optional faster ingestion and chat workflows. Then add calendar assistance, private notes, connected research and portable memory. Defer widgets, spoken replies, flashcards, niche services and elaborate dashboards.
