# Afterthought product and accuracy review · 17 December 2026

Investigation only. No app code changed. Sources: a read of the chat, retrieval, memory, speaker, policy and view code, plus a fresh install on an iOS 27.0 iPhone 17 Simulator. No real recordings, accounts or models were used, so answer quality was judged from the code path, not measured.

## The short version

Memo is built as a careful task-capture tool. Its most useful job is answering questions about what you heard. That job, "What's going to be on my midterm?", is the one the pipeline is worst at today. Memo sees a few short snippets per question, finds them mostly by exact words, and doesn't know a recording is a lecture or who the teacher is. Speaker labels start from a voice sample taken on the wrong microphone. The interface explains too much, buries the useful parts behind six drawer destinations, and has no way to let Memo just act.

Recommended order:

1. Rebuild question answering around whole conversations (section 1). This matters most.
2. Give every recording a digest: what kind of recording it is, who was there and in what role, key points, deadlines, and things asked of you (section 2).
3. Fix speaker identification for a wearable microphone (section 3).
4. Make Home a daily buddy instead of a setup checklist, and demote spoken task capture (section 4).
5. Add a trust setting so low-risk, reversible actions can run without asking (section 5).
6. Simplify navigation and copy, retune motion, and move work off the main thread (section 6).

---

## 1. Why answers are inaccurate

Ranked by impact. File references are to the current working tree.

### 1.1 Memo sees almost none of the recording

`respond` in `App/Support/Store+Chat.swift` caps all evidence at **2,500 bytes on the on-device model and 7,000 bytes on cloud models**, roughly 600 and 1,700 tokens. `retrieve` in `App/Support/Store+Memo.swift` returns at most **8 items, at most 3 lines from any one recording**, each a window of about 700 characters. A 50-minute lecture is around 40,000 characters. For "What's on the midterm?", Memo gets about three short excerpts of the lecture, picked by keyword, and never sees the part where the teacher listed topics unless those exact words matched.

**Fix.** Answer in two steps:

1. *Find* the relevant conversations using digests (section 2), dates ("today's class", "Tuesday") and search over transcript chunks.
2. *Read* the whole conversation, or the best-matching 5–10 minute stretch, and answer from it with timestamped citations.

Cloud models can take a full lecture in one request. On the on-device model, summarize each chunk against the question first, then answer from those summaries. Add a `read_conversation(id)` tool so the model can pull a full transcript when snippets aren't enough. Today the only built-in read tool is `search_library`.

### 1.2 Transcript lines are found only by exact words

The meaning-based (semantic) pool in `retrieve` covers confirmed memories, notes, recording summaries and conversation titles. **Transcript lines aren't in it.** They are reached only through SQLite keyword search. If the teacher said "exam", "test" or "what you need to know", a question about the "midterm" can miss it. The embedding is `NLEmbedding.sentenceEmbedding`, Apple's older and weaker sentence model, with a fixed 0.35 cutoff.

**Fix.**
- Embed transcript chunks of about 30–60 seconds, stored with their time ranges.
- Try `NLContextualEmbedding` (on-device) against the current model on a small labeled question set before switching.
- Expand each query before searching (midterm → exam, test, quiz, final, "on the test"). The model can do this in one cheap call, or a small synonym table can.
- Store vectors in SQLite instead of recomputing them in memory.

### 1.3 Nothing records what kind of recording it is or who held which role

There is no stored "this is a lecture, Speaker 1 is the instructor, this is a class you take on Tuesdays and Thursdays." `PeopleIndex.questions` in `App/Core/PeopleIndex.swift` spots a teacher only through hard-coded phrases ("is my math teacher") across ten fixed subjects. Conversation titles come from a 2–6-word prompt that forbids guessing who spoke. Without that structure, Memo can't tell that a recording was a professor explaining an exam (section 2 fixes this).

### 1.4 The default model is small

The default is Apple's on-device Foundation Model, a roughly 3B model with a small context window. It handles titles and short summaries well. It can't read a lecture and reason about it. The intro and Settings both recommend it ("On this iPhone is recommended").

**Decision for you.** AGENTS.md makes "remote processing off by default" an invariant, so I haven't assumed this changes. At minimum, setup should say plainly that question answering is much better with a cloud model, and offer one in a single step. Your ChatGPT plan sign-in already exists. If you want cloud question answering on by default, that invariant has to change.

### 1.5 Fixed rules answer before the AI does

`localReply` in `App/Support/Store+LocalReply.swift` and `Parse`/`ConversationIntent` catch messages by pattern before any model runs:

| Message pattern | Handled as |
|---|---|
| Anything starting with "who" | Answered from matching confirmed memories |
| Starts with "remember" | Saved as a memory |
| Contains "remind me" | Drafted as a reminder |
| "search my…" | Keyword search |
| Mentions "every time" or "whenever" | Drafts an automation rule |
| "actually…" | Treated as a correction |

This makes replies feel robotic and sometimes wrong, for example a "who said…" question answered from unrelated memories. **Fix.** Let the model pick tools for anything ambiguous. Keep the pattern shortcuts only for unmistakable commands, and for when no model is available.

### 1.6 Suggestions are generic and few

Memory suggestions need an exact quote from a line attributed to you, with no hedging and ending in a period, at most three per recording (`enrich`, `MemoryScan`). With speaker labels unreliable (section 3), almost nothing qualifies, and what does is generic. Better digests (section 2) and better owner detection (section 3) fix the input. The trust setting (section 5) fixes the review burden.

---

## 2. Recording digests (new)

When a recording finishes transcribing, write one structured, editable record per conversation:

- **Kind:** lecture or class, meeting, one-on-one, phone call, group hangout, solo note, background or media.
- **Setting and recurrence:** for example "ECON 101, Tue/Thu 10am", inferred from time of day and past recordings, then confirmed once.
- **Participants and roles:** You, Instructor, classmates. Ask once ("Who's the main speaker? → Prof. Lee") and remember it for that class.
- **Key points:** 3–7 bullets with timestamps.
- **Dates and deadlines heard:** "Midterm Oct 30, covers chapters 4–7 [12:41]".
- **Asked of you / you promised:** suggestions you can add with one tap. This replaces "Hey Memo, add…".

Digests then feed Home, search, People and question answering. They are what lets Memo answer "what's on my midterm" from a quick look-up instead of luck. On-device, build them chunk by chunk. With a cloud model allowed for recordings, use a single request. The existing `processRecordings` switch already governs this.

---

## 3. Speaker identification

### 3.1 Your voice sample is recorded on the wrong microphone

The voice-sample enrollment in setup (`App/Views/Intro.swift:887`) and the one in Memory (`App/Views/Memory.swift:519`) record on the **iPhone microphone** through `AVAudioRecorder`. Your recordings come from the **NotePin** worn on your body. Different microphone, distance and room sound change the voice embedding enough that the strict match in `VoiceEngine.identify` (`App/Audio/Voices.swift`, cosine ≥ 0.72 and a 0.08 lead) often fails or picks wrong.

The better path already exists: `embedding(url, ranges:)` builds a profile from lines you've labeled in a real recording (`Store+People.swift:186`). **Make that the default.** After the first import, ask "Which of these is you?" with two or three sample lines, build the profile from NotePin audio, and refine it every time you correct a label.

### 3.2 The best clue for a wearable is ignored

On a pinned microphone, the wearer is much louder and clearer than everyone else. Use per-segment loudness and signal-to-noise relative to the recording as a strong signal for "You", combined with the voice match. This should also stop teachers and friends being labeled as you, and you as them.

### 3.3 Lectures break the clustering

A distant lecturer in a reverberant room often gets split into several "Speakers", or merged with classmates, at the fixed clustering threshold of 0.7. Add a lecture rule: if one far-away voice holds most of the talking time, treat it as one speaker, label it "Instructor", and ask once who it is.

### 3.4 Recurring people aren't linked across recordings

Unknown speakers are numbered fresh in each recording. Group unnamed voices across the library and ask "Is this the same person as in Tuesday's recording?" Name once, recognize everywhere. This needs the consent wording that's already there.

### 3.5 Measure it

The PLAN gate for this (diarization error ≤ 25%, zero false named matches) still has no real-audio data. Label five of your own recordings by hand, consented, and score before and after these changes.

---

## 4. Product direction: a buddy, not a task inbox

What you described matches the code. Spoken tasks travel NotePin → Plaud → import → transcribe → scan → review, which takes minutes to hours. That's too slow for "add milk". Asking questions and getting a nudge now and then is where Afterthought can be useful every day.

- **Setup.** The first step still says "Talk normally. Memo catches requests" with a "remind me to send Morgan the budget" demo. Lead instead with asking: "Missed something in class? Ask Memo what was said."
- **Home today** is a setup checklist: Set up NotePin imports, Import recordings, Type a task, Try an example. It should become a daily view:
  - Today's conversations, each with a one-line digest.
  - Two or three questions suggested from recent recordings ("What did Prof. Lee say about the midterm?").
  - One gentle nudge ("You told Sam you'd send notes tonight").
  - The setup rows can live in an empty state that disappears once you have recordings.
- **Proactive help, opt-in** (SPEC already requires this): an end-of-day recap, a heads-up before an exam or meeting date that came up in a recording, and "you said you'd…" follow-ups.
- **Tasks:** keep the outbox and verified receipts. Stop pitching hands-free capture. Commitments surface as one-tap suggestions in digests. For urgent tasks, a Shortcut or Siri is faster anyway.
- **Personality:** the system prompt's "trusted chief of staff, no filler" voice is fine for answers, but a buddy needs a bit of warmth and initiative. Add a short "offer one useful follow-up when you notice something" instruction, tested so it doesn't turn into cheerleading.

---

## 5. Trust: let Memo act on low-risk things

Today:

- `RulePolicy.evaluate` (`App/Core/Policy.swift`) puts every **imported** recording into review or preview, and every Plaud recording is imported.
- Automatic actions from recordings made in the app are hard-disabled ("Recorded automation is not yet validated").
- Memories always need a Keep, except explicit "remember that…".
- Rules cap at 5 a day.

There is no global "just do it" setting.

**Proposal.** One setting, **How much should Memo do on its own?**

| Level | Behavior |
|---|---|
| Ask first | Current behavior. |
| Handle the small stuff (suggested default) | Without asking: save memories from your own voice, add private reminders and notes, label speakers. Show each one in a "Memo did" feed with one-tap Undo, and in the daily recap. |
| More | Also calendar events on your own calendar and to-dos in a connected list, with the same Undo. |

Sending, sharing, inviting, deleting and spending always ask. Keep the outbox, readback and caps.

**Decision for you.** This conflicts with HANDOFF.md's hands-free policy, which says imported recordings never execute and sets a shadow-mode release gate. Those were design targets and you own them. If you approve, HANDOFF.md, SPEC.md and the `Policy.swift` tests change together. Undo is the safety net here instead of a review queue.

---

## 6. Interface, motion and performance

### 6.1 Navigation

The drawer has six destinations plus Settings: New chat, Library, People, Memory, Activity and Apps. Library, People and Memory overlap, and Activity is mostly a review queue.

**Proposal: three places.**

- **Memo:** chat plus the daily Home view.
- **Library:** recordings and conversations, with people and dates as filters.
- **You:** what Memo knows, connected apps and settings.

Activity becomes a badge and an inline list where items need you.

### 6.2 Too much text

- Settings has 22 explanatory strings longer than 70 characters, and the app has about 50 over 60.
- Examples: the 300-character ChatGPT plan paragraph, the 280-character Plaud sync paragraph, "Deletes all recordings, transcripts, memories…".
- Home rows add second lines like "Check each one in Activity before anything is sent".

**Rule:** one short sentence at most under a control. Move the rest behind a "Learn more" sheet. Legal-style reassurance belongs in one Privacy page, not on every screen.

### 6.3 Motion

The app's motion is four tokens (`App/Design/Theme.swift`): springs of 0.15–0.28 s with zero bounce, plus a 0.98 press scale. Messages rise in. Streaming text replaces itself chunk by chunk with no reveal. The intro meanwhile uses glyph reveals, ripples and bursts (`App/Design/Expressive.swift`). That explains "some too basic, some too much".

Suggestions:

- Fade new streamed words in softly.
- Let the drawer and sheets follow the finger and carry release speed into the spring.
- Use one shared transition from a Home conversation row into its detail.
- Animate the "thinking" mark briefly.
- Trim the intro effects to one signature moment.

The skills you mentioned (Emil's design engineering, improve animations) aren't installed in this session. `better-motion` and `swiftui-expert-skill` are, and cover the same ground.

### 6.4 Performance (from code)

- The whole store runs on the main thread (`@MainActor`, and the project default). `retrieve` runs SQLite keyword search plus embedding scoring of up to 1,200 items on the main thread when a question is sent. The first question after launch computes many embeddings and can freeze the UI. Move retrieval to a background actor.
- While a reply streams, every token writes to `store.drafts`. Each `Bubble` reads `store.drafts` and filters all of `store.memories` (`App/Views/MemoView.swift`), and `MemoView.thread` filters every message on each render. Long chats re-render every bubble per token. Isolate the streaming bubble and pre-index memories by message.
- `people` scans every transcript line when its cache is invalidated, which happens on every import step.

### 6.5 iOS 27.0 Simulator observations

Fresh install on an iPhone 17 Simulator running iOS 27.0. The 27.1 runtime wouldn't create a device.

- Setup, Home, the drawer and Settings drew correctly in dark mode.
- **Accessibility bug:** with the drawer closed, its "Afterthought" title and "Settings" button stayed in the accessibility tree off-screen, on both Home and Settings. VoiceOver can probably reach hidden controls, despite `.accessibilityHidden(!drawer)` in `Root.swift`.
- The toolbar buttons (Menu, the Memo model picker, Library) didn't appear in the accessibility tree. This may be a limit of the tool; it needs a VoiceOver check on a phone.
- Taps took 1–3 s to respond, and one tap on Automations didn't respond at all. The Mac had about 86 MB of free memory with two Simulators running, and the app's main thread was idle when sampled. **This doesn't show the app is slow.** Measure on your iPhone 15 Pro with Instruments.
- Not exercised: chat answers (Apple Intelligence was still downloading), recordings, light mode, large text.

---

## Proposed next steps

1. **Question answering:** two-step find-then-read, transcript-chunk embeddings, query expansion, a `read_conversation` tool, and retrieval off the main thread. Build a small labeled set first: 20 questions over 3–5 of your recordings, including "what's on the midterm". Score before and after.
2. **Digests:** kind, roles, key points, deadlines, asks.
3. **Speakers:** enroll from NotePin audio, a loudness prior for the wearer, a lecture rule, and cross-recording linking.
4. **Home and setup redesign** around asking and the daily view.
5. **Trust setting**, after you decide on the HANDOFF policy.
6. **Navigation, copy and motion pass**, plus the accessibility fix for the drawer.

Each step keeps the local, no-model path working and is measurable on its own.

---

## Progress · 17 December 2026

Started on step 1. Details and verification are in [STATUS](../STATUS.md).

- **Done:**
  - Midterm-style search: filler words dropped, synonyms added, whole conversations or widened stretches read, date-scoped questions.
  - Evidence budgets sized per model, and a `read_more` tool.
  - Instructions for lectures.
  - Search off the main thread.
  - Fewer chat redraws while a reply streams.
  - The closed-drawer accessibility leak.
- **Found on the second pass:**
  - The old query searched for "going", which appears in almost every spoken line.
  - The open drawer leaves the Menu and Add buttons reachable by VoiceOver.
- **Still open from section 1:**
  - Transcript chunks in the semantic scan.
  - Vectors stored in SQLite.
  - The pattern shortcuts in `localReply`.
  - A real-recording question set.
- **Not started:** sections 2–6.

## Progress · 18 December 2026

Step 3, speakers. Details and checks are in [STATUS](../STATUS.md).

- **Found:**
  - Anyone who spoke for more than about a minute got no voice embedding, because the audio reader failed on a sliver of audio. The owner check skipped exactly the people most likely to be you.
  - On your phone, a worn NotePin hears its wearer 17 dB or more above other people in conversation, and a lecturer 15–25 dB below nearby voices.
  - Your saved voice from the phone microphone matched NotePin speakers at no more than 0.57, below the 0.72 bar.
- **Done:**
  - The reader and gathering fixes.
  - Loudness as support or veto for the owner match.
  - "Is Speaker N you?" for the closest unnamed voice.
  - NotePin samples replacing a phone-only profile.
  - A Debug-only numbers report for calibration.
- **Still open from section 3:**
  - Calibrating 6 dB, 10 dB and 0.6 from a fixed report run.
  - Linking unnamed speakers across recordings.
  - A lecture role ("Speaker 1 is the teacher") stored per recording.

## Progress · 18 December 2026, later

Steps 2 and 4, model-free first. Details are in [STATUS](../STATUS.md).

- **Done:**
  - Recording briefs: kind, dates heard, asks of you and your promises, with timestamps.
  - Home as a daily view: questions to ask, Coming up, Follow-ups.
  - "Heard in this recording" on the recording screen.
  - Briefs and upcoming dates in Memo's evidence, which costs fewer tokens than more transcript.
  - "Who said…" questions reach the recordings.
  - Setup copy that leads with asking.
  - Intro springs without bounce.
- **Next:**
  - A model-written brief per conversation (key points), chunk by chunk on device, stored with the topic.
  - Transcript chunks in the semantic index, so paraphrased questions find lectures.
  - "Add to Reminders" on a follow-up, through the existing outbox.
  - The trust setting (section 5), after your decision.
  - The Settings and drawer pass (section 6).
