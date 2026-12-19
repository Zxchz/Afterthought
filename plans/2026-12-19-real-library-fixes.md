# Fixes from the first real-library test (19 Dec 2026)

The owner authorized a test against their real library on their iPhone 15 Pro: 47 Plaud recordings (14–18 Dec 2026), about 70,000 transcript words. A Debug-only runner (`App/Support/AnswerReport.swift`) asked 19 everyday questions through the normal chat path and saved each reply with the evidence the model read. Answers were checked by hand against the transcripts. No transcript text, names or quotes are recorded here. The data stayed in a temporary folder on the Mac and is deleted after the test.

Models:
- **ChatGPT plan (GPT-6 Luna).** The first run hit HTTP 429 on every question. After the limit reset, a second run answered all 19, with no failures and about 5 s per answer.
- **Qwen 3.5 9B on the owner's Mac, through Ollama.** It took 30 s to 4 min per answer. Its runs were disturbed by a runner bug, now fixed, and then stopped in favour of ChatGPT.

### ChatGPT scorecard (19 questions)

| Result | Count | Questions |
|---|---|---|
| Good | 11 | Single-topic lookups, a follow-up, a person, advice, yesterday |
| Weak | 4 | Advice judged from the wrong recording; a week summary covering one day; follow-ups and asks nearly empty |
| Wrong | 4 | "Couldn't find" when a recording is titled for the topic; a conversation credited to a friend who wasn't in it; a family member's view taken from the wrong recording; a deadline described as the wrong kind of item |

Every wrong answer traces to retrieval (fixes 1 and 2) or to a missing date anchor (fixes 3 and 7). Where the right passage arrived, the model's reasoning was sound.

Retrieval was also replayed on the Mac with `Evidence.gather` against a copy of the database. It reproduces the phone's evidence exactly, so retrieval fixes can be measured without the phone.

## What went wrong, by cause

### 1. Retrieval picks recordings by one-word lines, not by what a recording is about (highest impact)
- **Symptom.** Some questions named a topic that a recording's own title and summary state outright. The model said it found nothing, because none of that recording's lines reached it. This happened for two of the 19 questions.
- **Cause.** In `Evidence.gather`:
  - The recording list is the first 8 recordings to appear in the top 150 lexical span hits, in bm25 order.
  - bm25 ranks very short lines highest, such as a one-word line. So recordings with many one-word matches win.
  - A recording whose title or summary matches the question comes back as a recording-level hit, but it never promotes that recording's lines.
  - Common verbs ("working") count as content terms and prefix-match "work…" across hundreds of lines.
- **Fix.**
  1. Rank recordings, not lines. Give each recording a score from:
     - the number of distinct query terms it matches across its lines;
     - a strong bonus when its title, summary or topic titles match;
     - a light recency tiebreak.
  2. A matching title, summary or topic always places that recording in the list.
  3. Add low-value verbs to `Recall.filler`, such as working, doing, done, saying and thinking.
  4. Ignore single-word lines as anchors unless the word is rare.
- **Check.** Add both missed questions as fixed-library cases in `RecallTests` with a synthetic library that has the same shape. Replay the 19 questions with the Mac probe: the right recording must appear in the evidence.

### 2. People: questions about a person ignore the lines that person spoke
- **Symptom.** The question was what the owner and a named friend talked about recently. The evidence held other recordings and no lines from the two recordings where that friend is a labelled speaker. A question about a named teacher's upcoming test got mostly an unrelated recording, plus three minutes of the lecture itself.
- **Cause.** Speaker labels aren't searchable. Lexical search only sees words, and the name is rarely spoken.
- **Fix.** When a query term matches a speaker label or a person memory:
  - add the recordings where that speaker talks, newest first, ranked by their line count;
  - choose passages around that speaker's lines.
- **Check.** A synthetic-library test where the person's name appears only as a speaker label.

### 3. Recording dates are import times for every Plaud recording
- **Symptom.** All 45 Plaud recordings have no capture time. Fifteen share one import minute. So "What did I do yesterday?" and "Summarize my week" read the wrong days, and every source says "date unverified".
- **Cause.** `Store+Plaud` parses `created_at` from `list_files` with ISO 8601 only. Every value came back unparsed, either because the field is missing, has another name, or uses another format.
- **Fix.**
  1. Have the Debug runner record the key names and the date format of one `list_files` item. Only the shape, no values.
  2. Parse the format Plaud actually returns: epoch seconds or milliseconds, or a space-separated date.
  3. Backfill `captured` for existing recordings by matching `importKey` to the list. This is a read-only listing call, made only after the owner approves it.
- **Check.** Unit tests for each date format. On the phone, the count of recordings without a capture time should drop to zero.

### 4. Ollama on the owner's computer silently cuts prompts to about 2,000 tokens
- **Symptom.** With stock Ollama 0.40, a 9,000-word prompt reached the model as 2,050 tokens. Afterthought sends up to 12 KB of evidence plus instructions to "Your computer", so most of it is dropped, possibly including the instructions.
- **Cause.** Ollama's OpenAI-compatible endpoint uses the model's default context (4,096), keeps about half of it for the prompt, and accepts no context option.
- **Fix.**
  1. When the address is Ollama (`/api/version` answers), send chat through Ollama's native `/api/chat` with `options.num_ctx` set to fit the request.
  2. Otherwise, compare `usage.prompt_tokens` with what was sent and warn in Settings › Intelligence when the prompt was cut.
- **Check.** An integration test against a local double that truncates.

### 5. Thinking text leaks into replies
- **Symptom.** A Qwen reply showed a stray `</think>` and repeated the answer after it.
- **Fix.** Strip `<think>…</think>` blocks, and anything before a lone `</think>`, in the OpenAI-compatible stream for every provider. Ask Ollama for `think: false` where it's supported.
- **Check.** A unit test on the stream parser.

### 6. The model credits other people's lines to the owner
- **Symptom.** A week summary credited another speaker's anecdote to the owner, though the evidence labelled the speaker.
- **Cause.**
  - The prompt says to separate speakers, but a 9B model needs it to be harder to miss.
  - Passages give the label only when the speaker changes.
  - Unlabelled lines are rendered with no speaker at all, which makes runs of lines ambiguous.
- **Fix.**
  1. Render every line with a speaker. Write "Unknown" for unlabelled lines, and "Owner (you)" in place of "You".
  2. Add one sentence to `Prompts.memo`: say "you" only for lines marked Owner.
  3. Drop the "said N% of it" detail, which suggests who spoke without being reliable.
- **Check.** Replay the summary question on the probe. Add a prompt test that every rendered line has a speaker.

### 7. Old relative dates are read as current
- **Symptom.** "What's due soon?" listed a "midnight tomorrow" deadline that was said days earlier. It also described a deadline as the wrong kind of item, because the line didn't say what was due.
- **Fix.** `Brief` and passage rendering should:
  - resolve "tomorrow" or "Monday" against the recording's capture time;
  - mark a date as past when it is;
  - leave a date unresolved when the capture time is unknown (see 3).
  Ask the model to say what a date refers to only when the passage says so.
- **Check.** `BriefTests` cases with a relative date said in an old recording.

### 8. Junk suggestions in review
- **Symptom.**
  - 11 suggested tasks in review had blank titles. They came from a cue word inside unrelated speech, such as "make a big to-do about".
  - 11 suggested memories came from unlabelled lines in group conversations. They read like facts about the owner but were other people's words or fragments.
- **Fix.**
  1. **Done in this change:** `Review.suggestions` never proposes a task without a title, and existing blank suggestions are declined on launch.
  2. **Still to do:** don't suggest memories from unlabelled lines in recordings with more than one speaker, and require a complete clause of at least 4 words.
- **Check.** A Recovery test for blank titles (done). A MemoryScan test for unlabelled lines.

### 9. "Usage limit reached" for any HTTP 429
- **Symptom.** All 19 ChatGPT-plan questions failed instantly with "Usage limit reached". A plain 429 can also be a short rate limit.
- **Fix.** Map only the usage-limit error codes to that message. For other 429s, honour `Retry-After` and retry once, then say "ChatGPT is busy, try again in a minute".
- **Check.** A `PlanAuth` test for each case.

### 10. Generic titles and summaries
- **Symptom.**
  - 28 of 47 recordings are titled "Recording".
  - 14 have no summary, and some summaries miss the main subject of a long recording.
  - Many topics are "Conversation at m:ss".
  - These weak labels also hurt fix 1, because titles and summaries are its strongest signal.
- **Fix.**
  - Generate titles and summaries with the selected model when the owner allows recording processing.
  - Without a model, title a recording from its top topic. Summarize long recordings topic by topic, not only from their opening.

### 11. "Did anyone ask me…" and "What should I follow up on?" ignore heard asks and promises
- **Symptom.** Both questions returned nothing or a single item. The briefs had recorded several asks from that week.
- **Cause.** Only date questions get brief items. Asks and promises reach the model only inside whatever passages lexical search happened to pick.
- **Fix.** Questions about asks, requests, follow-ups or promises get the brief asks and promises from the last 14 days first, the same way date questions get dates.
- **Check.** A RecallTests case. Replay both questions on the probe.

### 12. The model fills a gap instead of saying so
- **Symptom.** Asked about a conversation with a named friend, the model described a conversation that friend wasn't in.
- **Fix.** Add one sentence to `Prompts.memo`: when the question names a person and no item shows that person speaking or being spoken about, say so. Fix 2 removes most cases.

## Order
1. Fixes 1, 2 and 11 (retrieval). These are the biggest wins, testable on the Mac probe.
2. Fixes 5, 6, 8b, 9 and 12. Each is small.
3. Fix 4 (Ollama context).
4. Fix 3 (Plaud dates), which needs one approved read-only Plaud listing. Fix 7 depends on it.
5. Fix 10 (titles and summaries).

## Also done in this change
- **Audio removal.** Audio is removed from the iPhone once a recording is transcribed (owner decision, 18 Dec 2026), unless the owner turns on Settings › Advanced › Keep audio after transcribing. Audio recorded in Afterthought is the only copy and always stays. "Attach matching audio" restores playback.
- **Debug answer runner.** Reads `Documents/questions.txt` and writes `Documents/answer-report.json`. It runs once per launch, keeps the screen awake, and deletes its test chats afterwards.
