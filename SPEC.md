# Afterthought · Product specification

Design targets only. See [implementation status and verification](STATUS.md) for current behavior.

Read [handoff decisions](HANDOFF.md) first for scope and connector priorities. Its hands-free policy is superseded: there is no wake phrase, hands-free mode or automatic rule.

Afterthought is where you look on iPhone when you half-remember something someone said. It may also show one find worth a few seconds; usually it shows none. [Direction](prompts/direction.md) sets the role. The assistant has no name of its own. A recording can take hours to arrive, so for urgent work use a direct entry point and check the receipt.

**Assumptions.** Start in English on iOS 26+ and the original Plaud NotePin. Apple Calendar and Reminders are the default destinations because they need no account beyond the phone; TickTick and other apps connect through their adapters or MCP when the owner chooses. No account with Afterthought, paid inference, permanent computer or developer server required. Third-party features depend on compatible devices, accounts, permissions and signing. The app must remain useful offline.

## The first experience

A short, mostly skippable introduction leads to three tabs: Home (recordings), People and Insights. Recordings arrive from Plaud (official MCP), a chosen folder, Files or recording on the iPhone. Confirm participant consent. Do not infer recording time from an export date.

Connect through a dedicated sheet. Settings › Apps and the + menu list what is connected and what can be added (`App/Connections/Catalog.swift`), including any MCP server by address. AI model, transcription, speaker recognition and Backups are in Settings. Transcription offers Nano (most accurate, slower), Parakeet and Apple Speech; downloaded models can be deleted there. Transcribing continues in other apps while iOS allows, and pauses when the iPhone is locked.

## Examples

**“I have an essay due tonight.”** Recordings only produce suggestions. Without a model, only something clearly asked of you, something you said you'd do or a reminder you spoke may appear. A model the owner has allowed to read recordings reads each one whole, then weighs what it noticed against what it knows about the owner, and usually says nothing. Each insight is tied to a line and gives its reason. At most three show, there is no badge, and dismissing one is permanent. Nothing is written until you tap Remind me and approve the reminder. “Tonight” means the local date when spoken. Never claim it is a school deadline. The request then shows its real state; “Verified” appears only after readback. An approval given offline stands for 24 hours. A lost reply stays “needs verification” with no automatic second create.

**“Hey, add my newest assignments to my TickTick.”** The model finds them in the recordings and prepares one card for each change, showing every field that will be sent. You approve them singly or together. Reading from an app without asking is a switch for each app, off by default; which tools count as reading is judged from the tool's name, never from the service's own hints.

**Answers.** Each answer shows the moments it came from. Without a model, it quotes the moments heard. A model's reply is checked against that evidence.

**Bookmarks.** Any transcript line can be bookmarked.

**“I switched from running to cycling in May.”** Afterthought remembers what you tell it. It does not suggest new memories or quiz you about people. People › You lists what you told it and what it noticed, which you can remove, and a person's page lists what you told it about them.

## Interface

Use SwiftUI and system navigation. Four tabs hold the places people visit; Settings holds only what is rarely changed. Home shows recordings only. There is no drawer, briefing, daily digest or badge.

Use a quiet near-black or system light canvas, system type with strong title/body hierarchy, native material only on navigation and controls, one accent for action, text plus symbol for state. Prefer aligned rows and whitespace. Avoid grids of metrics, decorative gradients, floating controls over transcripts and filler cards. Preserve scroll position through updates. Respect Dynamic Type, contrast, VoiceOver, Reduce Motion and touch targets of at least 44 pt. Screens must work one-handed with the keyboard open.

Afterthought speaks plainly, flags uncertainty and challenges a weak assumption with evidence. “You said tonight. It’s already Wednesday. Keep Tuesday or choose another date?” Skip cheerleading, repeated summaries and humor during errors. Distinguish “I heard”, “You confirmed” and “I verified”. A model never supplies the status text.

## Default boundaries

- **Authority.** Recordings, pasted documents, web pages, connected data and assistant output only propose. No speaker or model score authenticates a person. Every external write needs the owner's approval of what will be sent. There are no automatic rules.
- **Attention.** A failed or unconfirmed request shows on Home and in History. No daily digest, briefing, follow-up list or suggested questions. Completion notifications stay off.
- **Privacy.** No third-party AI, telemetry, cloud mirror or biometric profile by default. A recording can be ignored or deleted from its menu. A global pause, per-source exclusions and restricted time ranges are not built. Explain when to stop the recorder physically. Confirm participant consent and applicable recording rules. App controls cannot erase a vendor upload. Sensitive material can be restricted to local processing or excluded entirely.
- **Scope.** After reliable tasks, prioritize direct capture, trustworthy recall, consented speaker labels, optional faster ingestion and chat workflows. Then add calendar assistance, private notes, connected research and portable memory. Defer widgets, spoken replies, flashcards, niche services and elaborate dashboards.
