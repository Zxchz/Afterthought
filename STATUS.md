# Afterthought · Smaller audio, and which recordings have it · 24 December 2026

**25 December:** published to `main` with a new README, setup guide and screenshots. The build before these document changes is installed on the owner's iPhone and opened with its library intact.

The owner wants to replay and reprocess recordings without large files, and to bring all audio back from Plaud. This replaces the seven-day default below, which never reached the iPhone. Branch `usefulness-pass`. No stored data or export format change.

- **Smaller copies.** Once a recording is transcribed, its audio is rewritten as 12 kbps Opus speech, about 5 MB an hour instead of 14.4. Why that rate: `research/2026-12-24-small-audio.md`. The original goes only after the copy has played through and been saved. Audio already on the iPhone is done when the app opens.
- **Never touched:** audio recorded in Afterthought, because it is the only copy.
- **Kept always by default.** 30 days, 7 days and Until transcribed remain choices.
- **Settings › Audio** separates "Audio here" from "Transcript only", shows space used, downloads missing audio without changing transcripts, and transcribes everything again (moved from Advanced). The + menu has "Get missing audio" while some is missing. Recordings without audio carry a small mark on Home, and each can be downloaded from its own page.

| Check | Observed |
| --- | --- |
| README suites | All 21 passed (Mac, synthetic data), with new checks for which audio may be rewritten or cleaned up. |
| Builds | Debug and Release for the iOS Simulator succeeded. |
| Accuracy, voices, timing | See the research note. |
| iOS 27.3 Simulator | Existing audio was made smaller on opening, already small files were left alone, and a small copy played. Download with a pretend Plaud: two found, 16 not there, transcripts unchanged, resumed after a forced quit. Light, dark and the largest text. |

**Not verified.** Live Plaud downloads, real voices and rooms after compression, and speed, heat and battery on the iPhone.

---

# Afterthought · Reprocessing downloads audio again, audio kept seven days · 24 December 2026

"Reprocess all recordings" skipped every recording whose audio had been removed, which was nearly all of them. Branch `usefulness-pass`. No stored data or export format change.

- **Missing audio comes back from Plaud** through the existing connection, one recording at a time, newest first. A recording older than the keeping time loses its audio again once transcribed, so space stays small.
- **Matching.** By the reference saved at import, with the same audio or length. Recordings imported before references existed are matched only by identical audio, among Plaud files no other recording owns. Anything unmatched keeps its old transcript, and the closing notice counts it.
- **Interruptions.** Progress is saved. A locked phone, a closed app or a lost connection pauses the run, and it continues when the app opens. Stop is in Settings › Advanced and Plaud and imports.
- **Reprocessing also refreshes** the summary, notes, song marks and kept voices, which came from the old transcript.
- **Seven days.** Plaud audio stays until the recording is seven days old (owner decision). Settings › Keep Plaud audio offers Until transcribed, 7 days, 30 days and Always. The old "keep" switch counts as Always. Audio recorded in Afterthought always stays. NotePin audio is about 14 MB an hour.

| Check | Observed |
| --- | --- |
| README suites | All 21 passed (Mac, synthetic data), with new checks for matching, keeping time and saved progress. |
| Builds | Debug and Release for the iOS Simulator succeeded. |
| Reprocess, iOS 27.3 Simulator | Pretend Plaud folder with real Nano. One recording matched by reference and one by audio; an unrelated file was ignored. A 2-day-old recording kept its audio and a 20-day-old one didn't. A forced quit resumed without repeating finished work. |
| Plaud not connected | The run waited, said why, and changed no transcript. |
| Appearance | Light, dark and the largest text for the new setting. |

**Not verified.** Live Plaud downloads for this path, whether Plaud still serves identical audio for the oldest imports, a real dropped connection, and anything on the iPhone.

---

# Afterthought · Nano transcription, deletable models, background work · 24 December 2026

The owner wants fewer mistakes in long, messy recordings and doesn't want to keep Parakeet. Why Nano: `research/2026-12-24-better-than-parakeet.md`. Branch `usefulness-pass`. No stored data or export format change.

- **Nano** (Cohere Transcribe 2 Nano, Apache 2.0) is a choice in Settings › Transcription beside Parakeet and Apple Speech. Downloaded on request (585 MB) at revision `98f452ae`, the last one before a decoder FluidAudio 0.18.7 can't load. Needs nothing from Parakeet.
- **No lost words.** Audio is cut at quiet moments, about a minute per checkpoint and at most 20 seconds per window. A window that hits the model's output limit is heard again in shorter pieces. Words the model leaves untimed get estimated times.
- **Delete** next to each downloaded model, with a confirmation. It also clears the prepared copy Core ML keeps, which was larger than the download. Transcripts stay. The best model left takes over; an unfinished recording continues with it. A model in use can't be deleted.
- **Background.** Any transcription that starts while the app is open now asks iOS for continued processing; before, only import batches did. No part of Nano uses the GPU, which iOS refuses in the background. If a model fails off screen, the recording waits at its checkpoint instead of switching to Apple Speech.
- **Locking the iPhone still pauses it**, because audio files are encrypted while the phone is locked. Changing that is the owner's decision.

| Check | Observed |
| --- | --- |
| README suites | All 21 passed (Mac, synthetic data), with new checks for cutting and word times. |
| Builds | Debug and Release for the iOS Simulator succeeded. |
| Real Nano, iOS 27.3 Simulator | Only Nano installed. Computer voice, wrong words: clear 0.5%, twice as fast 0.7%, added noise 1.7%, 5.6 minutes interrupted twice 0.5%. One easy voice says little about real rooms. |
| Off screen, Simulator | Checkpoints kept being saved with another app in front. The Simulator doesn't suspend this app, so this proves the app's side only. |
| Download, cancel, delete | Worked. Cancel left no model files; delete freed about 1.5 GB in the Simulator. |
| Appearance | Light, dark and the largest text. |

**Not verified.** Anything on the iPhone: whether iOS lets Nano use the Neural Engine in the background (published reports disagree), speed, heat, battery and real recordings. Parakeet was not downloaded again in this pass.

---

# Afterthought · Insights from understanding, not word rules · 23 December 2026

The owner used the previous build with a cloud model and got pointless, wrong suggestions. Causes and sources: `research/2026-12-23-understanding-not-rules.md`. Branch `usefulness-pass`. New fields are optional, so older rows and backups decode. No table or export format change.

- **Insights** (was Suggestions). With an allowed model, `Gist` reads each recent recording whole and takes notes; `Insight` weighs them against what the owner told the app, other recordings, and what was already shown or dismissed. At most two per round and three on screen. Code checks that the lines exist and no name was invented; it no longer picks candidates by wording. Without a model the old rules still run.
- **Music.** Apple's on-device sound classifier marks sung lines. They stay readable, labelled Music, and are left out of titles, summaries and insights. Needs the audio, so already-transcribed recordings can't be marked.
- **Voices.** An unnamed speaker's voice print is kept on the iPhone for 30 days, so naming them works after the audio is removed. Prints are not in backups or exports. A matched voice only labels; it grants nothing.
- **Splitting.** Only after ten silent minutes, or a clear change of people and subject with five minutes either side. Existing recordings are rejoined once, except where the owner edited the topics.
- **Tabs.** Home, People, Insights. Saved is gone; what the owner told the app is under People › You, with removable guesses noticed in recordings. "What it added" left Settings; it is a link in Apps once something has been sent.

| Check | Observed |
| --- | --- |
| README suites | All 21 passed on the final code (Mac, synthetic data). |
| Builds | Debug and Release for the iOS Simulator succeeded. |
| Insights, held-out set | Stand-in model (Claude Sonnet): 4 told from 15 recordings, all 4 worth it, 3 of 4 accurate (4 if one ambiguous day is read kindly). 4 of 14 clear moments shown. **Accuracy is below 90% and recall is below the half that was asked for.** |
| iOS 27.3 Simulator | Insights, You, transcript with Music lines, Settings, dark and the largest text, with a pretend model. |
| Music | Computer-made singing: 8 of 8 sung lines marked; talk over music kept. |
| Voice memory | Computer-made voices: a speaker named after the audio was gone was recognized in the next recording; a stranger was not. |
| Existing library | One written by commit `3d7e898` kept all 3,735 items; topics went from 445 to 55 across 44 recordings. |

**Not verified.** GPT-6 Luna, real songs, real voices and the iPhone. The last wording change (summaries say "you", not "Owner") came after scoring.

---

# Afterthought · Tabs, people as projects, suggestions, requests that act · 23 December 2026

The owner answered a questionnaire after using the one-screen build. Role: top of `prompts/direction.md`. Branch `usefulness-pass`. New fields are optional, so older rows and backups decode. No table or export format change.

- **Tabs.** Home (recordings only), People, Suggestions, Saved. The owner chose three; Suggestions has its own tab because Home shows recordings only.
- **Titles and summaries.** Every recording gets a title when it has none worth keeping, and one sentence. Existing recordings are filled in over time. The "often said" words are gone.
- **People.** Facts you add, past questions, each shared recording once, and a field that asks about that person.
- **Suggestions.** `App/Core/Gist.swift`, `FindReview.swift`. Without a model: only plain requests and promises. With an allowed model: it picks, words and may add up to two ideas from a recording, each tied to a line.
- **Requests that act.** A change request can reach any connected app, prepare several cards, and approve them together. Every field to be sent is on the card. Lookups without asking are a switch for each app, off by default.
- **Consent.** Choosing a cloud service turns on sharing and reading recordings, and the screen says so. On-device stays the default. Audio is not sent to the model.

| Check | Observed |
| --- | --- |
| README suites | All 21 passed (Mac, synthetic data). |
| Builds | Debug and Release for the iOS Simulator succeeded. |
| Suggestions, held-out set | With a stand-in cloud model (Claude Sonnet): 13 of 14 worth it, 13 of 14 clear moments. Rules only: 3 of 4, 3 of 14. **Rules only misses both targets.** On hard snippets with the model: 25 of 34 (74%). |
| iOS 27.3 Simulator, pretend AI and pretend TickTick | Titles and summaries, suggestions, a person's facts and a question about them, two tasks prepared and approved together (the service received exactly those two), a calendar event added and read back as verified, Saved, the recording bar, dark, and the largest text. |
| Existing library | One opened by an earlier build opened in the new one with the same record counts. |

**Not verified.** No real model wrote titles, summaries or suggestions in the app, and their wording was not scored. No real app, account, recording or iPhone was used. The held-out answer scores below were measured before this change. The README's picture of Home is out of date.

---

# Afterthought · Look it up, plus one rare find · 23 December 2026

Brief: `prompts/usefulness-pass.md`. Role: `prompts/direction.md`. Scores: `evals/messy/README.md`. Branch `usefulness-pass`. No table or export format change; new fields are optional, so older rows and backups decode.

- **Role.** One screen: search or ask, recordings by day, and at most one find a day. The drawer, briefing, follow-ups, suggested questions, suggested memories, people quizzes, review queue and app directory are gone. Stored suggestions and memories are kept.
- **Finds.** `App/Core/Finds.swift` replaces the old briefs. It asks who was addressed, whether it still matters after the conversation, whether it was taken back, and which day was meant. It stays quiet when unsure, and shows no date when the recording's own date is unknown. Dismissal is stored on the recording. An untouched find leaves after three days on screen.
- **A model may pick, never add.** When a cloud model is allowed to read new recordings (`Let this service read new recordings`, off by default), it chooses among numbered candidates from short excerpts. An unreadable or failed reply leaves the rules' choice.
- **One a day.** Dealing with a find doesn’t bring up another until tomorrow.
- **Answers.** Search uses the question's meaningful words, titles, speakers, dates and other ways of saying them. On the iPhone alone the app shows the moments themselves, because the on-device model mixed up who said what; it still writes advice. The same question now finds the same moments after a relaunch. If only loosely related words matched, it says it couldn't find it.
- **Dates.** Plaud's own time format is read. A recording with no known date says so and never makes "tomorrow" look resolved.
- **Connections.** Plaud, Apple Reminders and Calendar, and the chosen model. Each shows its real state and one action. Simultaneous calls share one token refresh, and a renewed token that can’t be saved is kept and saved again on the next call. An approval given offline stands for 24 hours. Busy, plan limit, offline and server errors read differently.

| Check | Observed |
| --- | --- |
| README suites | All 21 passed on the final code (Mac, synthetic data), including `FindsTests` and `ConnectionTests`. Speech tests (`Benchmark`, `Ingestion`, `Long`) ran on this Mac and passed. |
| Builds | Debug and Release for the iOS Simulator succeeded with Xcode 27.3. |
| Finds, held-out set | Rules only: 6 of 8 worth it (75%), 6 of 14 clear moments (43%). **Misses both targets.** With an allowed model (Claude Sonnet stand-in): 12 of 13 (92%), 12 of 14 (86%). Before: 2 of 14, 2 of 14. |
| Answers, held-out set | With an allowed cloud model (stand-in): 20 of 20. On the iPhone alone: 11 of 20 (55%), about the same as before this pass (10 of 20), but with nothing retold wrongly. **Misses the 85% target.** Nothing invented in either. |
| Older eval (`MemoEval`, on-device model) | 33 of 36, down from 35. Two questions with no answer were answered anyway and one answer was wrong. The app no longer lets this model write such answers. |
| Existing library | A library written by the previous version's code opened in the new code and in the app. Every recording, line, topic, memory, chat, rule and pending suggestion was still there afterwards. |
| Fresh reviewers (Sonnet; brief, role page and screenshots only) | The first found three serious problems and the second found one. All four were fixed. No third review was run after the last fix. |
| iOS 27.3 Simulator, 44 invented recordings | One question, nothing in mind, two weeks away, first run, dismissal and Undo, a reminder added to the Simulator's Reminders, Plaud needing sign-in, light, dark and the largest text. The first screen is complete about 1.6 seconds after opening. |

**Motion (later on 23 Dec).** Screens no longer swap, drop in or scroll away without showing where things went. Causes, fixes and what is still unwatched: `research/2026-12-23-fluid-motion.md`. All 21 suites and both builds passed again. Checked from Simulator recordings only.

**Apps and speech (later on 23 Dec).** The Apps page lists connected apps and ones to add, from Settings and the + menu; the first pass had removed the way to add any. Parakeet Multilingual is gone: its download is deleted at launch and anyone using it moves to Parakeet English if installed, otherwise Apple Speech. Old transcripts stay. Checked in the Simulator: adding, a rejected token, relaunch and disconnecting against a pretend local service, dark, and the largest text. No real service sign-in was tried. All 21 suites and both builds passed. Research: `research/2026-12-23-finding-your-way.md`.

**Not verified.** An earlier build was installed on the iPhone, but nothing was checked there. Nothing ran on real recordings, or against Plaud, ChatGPT or any other account. Model results come from a stand-in, not from the model you'd use. No release gate advanced.

---

# Afterthought 0.5 · Production pass: clarity, grounded Memo, memory import · 18 December 2026

Brief: `prompts/production-pass.md`. Branch `production-pass`. Audit, verdicts and ranked backlog: `prompts/backlog.json`. Schema 4: no table change. Older apps refuse the store, because memories may now carry the new `imported` basis. Export format is unchanged. `SourceRef.batch` is optional, so older rows decode.

- **Background speech (owner report).** New `Clarity` scores each line from recognizer confidence (at least 0.4) and text coherence. Unclear lines make no dates, asks, promises, task suggestions, memories or people questions, and they are left out of Memo's evidence. The transcript dims them, and a mostly unclear recording is classed as Background audio.
- **People questions (owner report).** Filler words, interjections, question words, and assistant or product names (Claude, ChatGPT, Alexa, Siri, Memo) are never asked about.
- **Briefs.** A date binds to an event in the same clause. "Saturday the tenth" uses the day number. Practice exams and "time to test" are not events. "Before then" names the day. Follow-ups end at a word boundary.
- **Memo.** Retrieval and routing moved to Core and run off the main actor. New instructions: cite item numbers, name the speaker, abstain when the items don't answer, and make at most one specific offer. Citation lists, ranges and bracketed times are normalised. "Who is Sam?" uses the model when one is ready. With no model, Memo answers from search instead of failing. Questions that start with "Remember what…" are no longer saved as facts. Quoted speech no longer triggers the false-receipt guard. Follow-ups keep the last grounded answer. Sources show the date and time only.
- **Advice questions (owner report).** "What can I improve on in my social life?" matched no words, so Memo read nothing and said it couldn't find suggestions. `Evidence.reflective` spots requests for advice, feedback or improvement. Those questions now also read the three most recent conversations, preferring ones where you speak, and get an instruction to judge you only by your own lines and give two or three specific suggestions with sources. None of the 36 eval questions take this path. On the iOS 27 Simulator, the on-device model gave cited suggestions and credited Sam's ask to Sam.
- **Model under your message.** Each question shows the service and model that answered it, such as "ChatGPT plan – GPT-6 Luna". Replies no longer carry the label. Replies made without a model show none. Older chats take the label from the reply.
- **Audio leaves the iPhone after transcription (owner decision).** Once a recording is transcribed, labelled and organized, its audio is removed from the iPhone, because Plaud, or the folder or app it came from, keeps the original. Audio recorded in Afterthought is the only copy and always stays. Settings › Advanced › Keep audio after transcribing turns removal off. The recording shows "Audio removed · in Plaud", and Attach matching audio restores playback. Removal runs after processing and on launch, and also clears leftover `.slice.caf` files. Afterwards, Reprocess all recordings and the background voice recheck skip those recordings. On the owner's phone (19 Dec): 42 recordings released, all 10,431 transcript lines kept. Kept: 2 recorded in Afterthought, 1 still transcribing, 2 with no transcribed lines.
- **Real-library test (owner-authorized, 19 Dec 2026).** A Debug runner (`AnswerReport.swift`, `AFTERTHOUGHT_QUESTIONS=1`) asked 19 questions on the owner's iPhone through the normal chat path. ChatGPT plan results: 11 good, 4 weak, 4 wrong. The wrong ones came from retrieval and recording dates, not reasoning. Plaud recordings have no capture time, and stock Ollama cuts prompts to about 2,000 tokens. The findings and an ordered fix plan are in [plans/2026-12-19-real-library-fixes.md](plans/2026-12-19-real-library-fixes.md).
- **No blank suggestions.** `Review.suggestions` no longer proposes a task without a title. A cue word inside unrelated speech, such as "a big to-do about", used to leave blank tasks in review. Existing blank suggestions are declined on launch; on the owner's phone that cleared 11.
- **No more Memo (owner decision).** The assistant is just Afterthought. The request phrase setting, the Automations screen, chat rules ("whenever I ask…"), the model's create_automation tool and spoken "Memo, remember that…" are gone. Recordings still suggest requests and promises in natural speech ("remind me to…", "I'll send…"), and you approve each one. Typed "add buy milk to reminders" still drafts one without a model. Stored rules stay in the database and in backups but no longer run. The data folder and the `Memo-<id>` markers keep their names, and readback accepts both the old "Added by Memo" and the new "Added by Afterthought" note, so pending writes still verify.
- **Memory import.** Memory: + › Import from another assistant. You copy a prompt, then paste the reply or open a text, Markdown or JSON export (also from Files or another app). Parsing uses rules only. Instructions and secrets are held back, and conflicts show the existing memory. Items arrive as suggestions labelled "Imported from ChatGPT" and linked to their batch. You can keep all of a batch or remove it in one action. Re-imports and restarts add nothing twice, and the pasted text isn't kept.
- **Screens.** Settings, Apps and NotePin copy is cut to one sentence per control, with no developer identifiers. Activity groups Needs attention, Pending, Suggestions and Verified. The recording screen has a solid bar. Destructive actions ask first and have no full-swipe. Refused iOS access offers Open Settings. Appearance offers Automatic. Accessibility text sizes stack Home rows and keep drawer labels whole.

| Check | Observed |
| --- | --- |
| All suites | 22 passed in one run (rerun after the last change) (README commands plus new `ClarityTests` with 35 checks and `MemoryImportTests` with 52). Debug Simulator and Release (generic iOS, unsigned) builds succeeded with no warnings under `App/`; the Release binary has no fixture loader. |
| Memo eval (`Tests/MemoEval.swift`, 36 synthetic questions, Apple on-device model on this Mac) | Baseline 29/36 all checks (routing 36, evidence 22/26, answers 23/26, abstentions 4/7, cited 10/24). Final `after-8`: 35/36 (routing 36, evidence 26/26, answers 26/26, abstentions 6/7, cited 15/26). Fresh rubric review (`evals/memo/review.json`, on after-5): 167 → 229 of 330. Still weak: q22 pads an abstention; "you told me" is still used for things others said. |
| iOS 27 Simulator, synthetic library | Home shows the right dates and follow-ups and no reels items. The import flow works from paste to review to suggestions. The reels recording is dimmed and labelled. Automatic follows dark mode. AX5 Home and drawer have no truncation. Screenshots are in `Screenshots/fixed/` (gitignored). |

**Not verified.** No physical device in this pass. Clarity thresholds aren't calibrated on real NotePin audio, and Parakeet lines carry no confidence, so for them only the text check applies. VoiceOver was checked by tree reads, not by listening. Medium and low backlog items are mostly still open. The trust setting and cloud-by-default answering wait for the owner (DEC-01, DEC-02). No release gate advanced.

---

# Afterthought 0.4 · Recording briefs and a daily Home · 18 December 2026

Steps 2 and 4 of the [product review](research/2026-12-17-product-review.md), model-free first. No schema, export or policy change: briefs are derived from transcripts on demand, cached in memory by a transcript signature, cleared on erase, and never stored or backed up. Heard asks are suggestions and never become actions on their own.

- **Briefs.** New `Brief` (`App/Core/Brief.swift`) reads a transcript and returns what kind of recording it was (class, meeting, conversation, note to self or plain recording, from speaker shares and classroom or meeting words), dates mentioned with an event ("the midterm is next Thursday", "quiz on Tuesday", "rent is due 1/5", "in two weeks"), resolved against the day of the recording and dropped when past or past tense, what someone asked of you ("make sure you read…", "can you send…", with conversational "can you believe…" excluded), and what you promised in your own labelled lines ("I'll email…").
- **Home.** Below the greeting: up to three questions worth asking ("What was covered in today's class?", "What do I need to know for the midterm?"), **Coming up** with a calendar tile per heard date, and **Follow-ups** for recent asks and promises. Every row opens the moment it was said. Home staggers in once per launch with the existing `entrance` values, and Reduce Motion keeps it to a fade.
- **Recording screen.** "Heard in this recording" lists the same items; a tap scrolls to the line and highlights it. The meta line names the kind, such as "Class".
- **Memo.** Each recording Memo quotes carries its brief in the citation detail (under 600 bytes). Questions about dates, deadlines or exams first get the dates heard in the last 30 days with quotes and timestamps, capped at a quarter of the evidence budget, which often answers before any transcript is read.
- **"Who" shortcut.** "Who is Sam?" still answers from confirmed memories without a model. "Who said…", "who was at…" and questions naming a class, meeting, today or yesterday now go to the recordings.
- **Copy and motion.** The setup page leads with asking ("Ask about anything you heard.") rather than request capture. Home's empty and review lines are shorter. Twelve springs in the intro had bounce 0.3–0.6; all are now 0, so the intro settles instead of wobbling.

| Check | Observed |
| --- | --- |
| New `Tests/BriefTests.swift` | Passed, 27 checks: class, meeting, note and plain-recording kinds; "next Thursday" from Thursday, Friday and "next Wednesday" from Monday; this week's Tuesday; Saturday; "in two weeks"; a month-day and a slash date rolling into next year; past-tense and "last Monday" dropped; dates before the recording dropped; asks and promises with their exclusions; the owner's lines never asks; the digest format and size. |
| All suites and builds | All 20 suites passed in one clean run with no source changes during it (RecallTests 29, ProximityTests 27 and BriefTests 27 checks). Debug Simulator and Release device builds succeeded with no warnings under `App/`. A signed Debug build of this state is installed on the iPhone 15 Pro for your evaluation. |
| iOS 27.0 Simulator | A synthetic 41-second class recording (macOS `say` voices) imported through the document handler and transcribed with Parakeet English copied from this Mac (Apple Speech assets weren't installed on the Simulator). Home showed one question, Quiz (Tue 22, in 4 days) and Midterm (Thu 24, in 6 days) under Coming up, and two follow-ups. VoiceOver reads each row with its full date. A row opens the recording; its "Heard in this recording" lists the same four items. Checked in dark and light. The Simulator found a real bug, now fixed and tested: "next Thursday" said on a Friday resolved to the week after. |

**Not verified.** No model answered a question on the Simulator or the iPhone in this pass. Briefs only see what transcription and speaker labels give them: without speaker recognition there are no promises, a class with few classroom words reads as a plain recording, and a date said by someone else about their own plans can appear under Coming up. Briefs have not run over your recordings. Settings copy, the drawer's sections and the open-drawer VoiceOver leak are unchanged. No release gate advanced.

---

# Afterthought 0.4 · Who was closest to the NotePin · 18 December 2026

Step 3 of the [product review](research/2026-12-17-product-review.md). No schema or export change: `Voice` gains an optional `recordingSamples`, voices stay out of backups, and older rows decode unchanged. Approval, outbox and readback paths are untouched, and voice matches still never grant authority.

- **Long speakers were never checked.** `VoiceEngine.embedding(_:ranges:)` gathers up to a minute of a speaker's lines. Once it neared a minute it asked the reader for a sliver of audio, the resampler returned no frames, and `VoiceEngine.samples` treated that as damage and threw. Anyone with more than about a minute of speech, usually the wearer, got no voice, so "Check my voice again", the background owner check and "Remember this voice" skipped them silently. The loop now stops with less than a second of room, and the reader skips an empty conversion instead of failing. The reader fix also covers a diarization window or a Parakeet chunk that ends just past a file's last frames.
- **Loudness.** A worn NotePin hears its wearer far louder than anyone else. New `Proximity` (`App/Core/Proximity.swift`) measures each diarized segment (80th percentile of 30 ms frame levels), takes a length-weighted median per speaker and names the closest speaker only when it leads every other speaker with at least 4 seconds of speech by 6 dB. Owner matching now combines voice and distance: a clear voice match (0.72, lead 0.08) still counts unless the voice is 10 dB or more below the loudest speaker, and the closest speaker counts from 0.6 (lead 0.04). Other people's matches are unchanged. Diarization and the owner recheck both apply it, and lines already marked as the owner take part in the loudness comparison.
- **Learning your voice from the NotePin.** The phone-microphone sample from setup sounds different from the NotePin. The first sample taken from a recording now replaces a profile made only from phone samples, and later phone samples no longer change it. When a recording has no owner lines and an unnamed speaker was clearly closest, the recording asks "Is Speaker N you?" One tap names them in that recording and learns the voice from those lines. "No" dismisses it. Loudness alone never labels anyone. The suggestions are a local preference, cleared on erase and restore.
- **Speaker report (Debug only).** Launching a Debug build with `AFTERTHOUGHT_SPEAKER_REPORT=<count>` writes `Documents/speaker-report.json` for the most recent recordings: speech seconds, levels, owner similarity, old and new decisions, and label counts. It changes nothing in the library and contains no audio, text, titles, dates or names.

| Check | Observed |
| --- | --- |
| New `Tests/ProximityTests.swift` | Passed, 27 checks. It reproduces both failures of the old rule (the wearer at 0.66 similarity missed; a similar voice 14 dB quieter labelled as the owner), then checks levels, pauses, silence, the weighted median, wearer selection (louder voice, similar levels, a short interjection, a solo memo, a lecture's nearby classmate), the owner rule's thresholds and leads, and profile learning from phone and NotePin samples. |
| All suites | The 17 earlier suites, RecallTests and ProximityTests passed. |
| Builds | Debug for generic iOS Simulator and Release for generic iOS succeeded with `CODE_SIGNING_ALLOWED=NO`. A signed Debug build was installed on the iPhone 15 Pro over 0.4 (5), keeping its library. |
| Mac diarizer harness (FluidAudio 0.18.7, synthetic `say` voices, nothing from the library) | Conversation, owner at full gain and a friend at 0.18: owner labelled You under both rules. Lecture, a far lecturer at 0.08 and a nearer classmate: nobody labelled You, the classmate is the one asked about. Look-alike, the owner's own voice at 0.06 behind a friend at 0.5: the old rule labelled the far voice You (similarity 0.91), the new rule labelled nobody. A filter imitating a phone microphone left similarity at 0.999, so the harness can't show the microphone mismatch. A 48 kHz speaker with 73, 92 and 117 seconds of lines failed under the old code every time and gave a voice after either fix. |
| iPhone 15 Pro, own recordings, numbers only | The library has three recordings over 10 seconds with audio on the phone, 19–20 minutes analysed each. Diarization took 13–27 s per 20 minutes. **Before the fix** the longest speakers had no similarity at all, which is how the bug was found. **After the fix**, in a conversation the closest speaker (95.5 s, 17.3 dB above the next voice) matched the phone-microphone profile at 0.756 and is now recognised; the other voices scored 0.03–0.15. In a lecture-like recording the main voice (401 s, 24.7 dB below the closest) scored −0.08, and two nearer voices 0.54 and 0.57, below every threshold, so no one there was labelled You. The third recording's voices scored at most 0.46. |

**Not verified.** Three recordings are too few to calibrate 6 dB, 10 dB and 0.6, and none of them exercised the relaxed 0.6 match or the veto. Whether the 0.54–0.57 voices in the lecture were you is unknown; answering "Is Speaker N you?" there would teach Memo your NotePin voice. A NotePin in a bag or on a table hears everyone at similar levels: then no one is closest and the veto rarely applies, which falls back to voice alone. In a lecture where you never speak, a neighbour can be the closest voice, so the question can name the wrong person; "No" clears it. Speakers aren't linked across recordings yet, and the open drawer still leaves Menu and Add reachable by VoiceOver. Parakeet still stops if a recording's final chunk converts to no audio. No release gate advanced.

---

# Afterthought 0.4 · Answers from whole conversations · 17 December 2026

Follows the [product and accuracy review](research/2026-12-17-product-review.md). No schema, export or policy change. Approval, outbox and readback paths are untouched.

- **Questions about recordings.** Memo used to see at most 8 snippets of about 700 characters, 3 per recording, found by keyword, within 2,500 bytes on the on-device model and 7,000 elsewhere. For "What's going to be on my midterm?" the query searched for "going" and "midterm", so a lecture where the teacher said "exam" returned filler. Now `Recall` (`App/Core/Recall.swift`) drops spoken filler, adds synonyms (midterm → exam, test, quiz, final; homework → assignment; teacher → professor and others), and reads matches as whole conversations when they fit, or as stretches around the matches widened up to five minutes either side. Recordings share the budget by match strength. Questions naming a period ("today's class", "Tuesday's lecture", "yesterday", "last week") read that period's recordings first, even without a word match. Passages carry timestamps, speakers and, when one voice said at least 60% of it, that speaker's share, so Memo can treat them as the teacher.
- **Budgets by model.** Evidence is 4,500 bytes on the on-device model, 12,000 on a computer, a custom endpoint or Private Cloud Compute, and 28,000 on hosted providers. Context sharing still gates all of it. Hosted requests are larger, so per-question token use rises on paid keys.
- **read_more.** A new built-in tool lets the model read the rest of the conversation around a cited passage.
- **Instructions.** Memo is told that many recordings are classes or meetings where the owner listens, that a dominant speaker is probably the teacher or presenter, and that wording differs between a question and a transcript.
- **Main thread.** Keyword search and sentence embeddings for a question now run off the main actor on a read-only connection. Vectors are still cached in memory.
- **Chat redraws.** Only the reply being streamed reads the live draft, and replies that saved no memory skip the memory scan, so each streamed word no longer redraws every message.
- **Drawer accessibility.** With the drawer closed, its title and Settings button were readable off screen on iOS 27. They are now collapsed into one hidden element and no longer take touches.

| Check | Observed |
| --- | --- |
| New `Tests/RecallTests.swift` | Passed, 29 checks. It first reproduces the failure on the old query (the top 8 lines miss every exam line in a synthetic 50-minute lecture full of "going"). Then it checks terms and synonyms, an exam line in the top 3, operator stripping, the lecture read with all five exam lines, timestamps, the budget, a whole conversation when it fits, the densest stretch under a tight budget, time windows (today, yesterday, this week's Tuesday, last Thursday from a Thursday), period recordings without a word match, ignoring matches outside the period, and the dominant speaker. |
| Existing suites | Recovery, Deterministic, Everyday, DriveRecovery, Conversations, RecordingSyncTests, PeopleLookup, MemoryScanTests, LibraryPerformance, SubscriptionAuth, CalendarSplit, Backup with Desktop (Node), PlaudInbox (Python), Benchmark, Ingestion and Long passed, before and after the change. |
| Builds | Debug for generic iOS Simulator and Release for generic iOS built with command-only `CODE_SIGNING_ALLOWED=NO`, with no warnings in changed files. |
| iOS 27.0 Simulator | On an iPhone 17 Simulator running iOS 27.0, with the drawer closed, only one unlabeled placeholder remains in the accessibility tree. The open drawer lists every item. The menu, model picker and Library toolbar buttons are present. |

**Not verified.** No model answered a question in this pass: the simulator had no recordings, and Apple Intelligence was still downloading. Answer quality with real lectures, on-device context limits at 4,500 bytes, and token cost on hosted providers need your recordings and the iPhone 15 Pro. The semantic scan still excludes transcript lines, so a paraphrase with no shared or synonym word can miss. With the drawer open, the Menu and Add buttons behind it stay reachable by VoiceOver. Speaker identification, recording digests, Home and the trust setting from the review are not started. No release gate advanced.

---

# Afterthought 0.4 · App switching and TickTick sign-in · 14 December 2026

- Face ID starts on foreground entry when App Lock is enabled. The privacy window covers the navigation stack and presented sheets while preserving their state. A cancelled or failed authentication offers a retry. Backgrounding or losing protected data invalidates any pending attempt. The recovery key stays in the open setup sheet during an app switch, and confirmation only dismisses the sheet after Keychain persistence succeeds.
- **Apps → TickTick** opens TickTick’s hosted MCP OAuth flow. The direct token connector remains available as **TickTick with API token** for verified delivery to a private list. TickTick’s public metadata advertised dynamic registration, PKCE S256 and the two task scopes. No registration or account access was attempted.
- The iOS Simulator Debug build and isolated simulator launch succeeded. Synthetic backup restore, migration and delivery recovery passed. The simulator automation client could not inspect the UI because the global developer directory points to Command Line Tools. The app-switch walkthrough, physical Face ID timing and live TickTick sign-in and readback remain open. No release gate advanced.

---

# Afterthought 0.4 · Apple and Google calendars, ChatGPT host ID fix · 14 December 2026

**ChatGPT host ID.** On a personal iPhone, OpenAI rejected the first authorize request with `invalid_authorize_request` on `ext_agent_host_id`. The [open-source overview](https://developers.openai.com/siwc/token-sharing-open-source) accepts `urn:uuid:<UUIDv4>`, a JWK thumbprint URN or `did:key`. The build had sent a bare UUID. The host ID is now `urn:uuid:` plus a lowercase UUID, and a bare UUID saved by the earlier build keeps its value with the prefix added. Every authorize value is now strictly percent-encoded. The callback, token exchange and plan inference have still not run on hardware.

**Calendars.** EventKit shows every account on the iPhone, so Google calendars synced in iOS Settings used to appear under "Calendar and Reminders". That connection is now **Apple Calendar and Reminders** (existing rows are renamed, and their permissions are kept). Its settings list calendar accounts with switches. Accounts that look like Google (iOS names them "Gmail" by default) start off. Reads, the default calendar for new events and prefetch use only included accounts. Readback still searches every calendar, so an earlier write is never repeated. Reminders are unchanged, because Google doesn't sync tasks over CalDAV. **Google Calendar** is a new connection to Google's hosted Calendar MCP server (`calendarmcp.googleapis.com/mcp/v1`). It uses Google OAuth with PKCE and the four scopes Google lists for that server, with no secret. Every scope must be granted. The token is refreshed through the existing MCP path, which now omits an empty `resource` parameter. Disconnecting revokes the grant at Google. It also answers plain calendar questions without naming the connection. It needs a builder-supplied iOS OAuth client marked for AI agents ([setup](SETUP.md)). The stock build has none, and the connection says so.

| Check | Observed |
| --- | --- |
| Builds | Debug for generic iOS Simulator and Release for generic iOS succeeded with `CODE_SIGNING_ALLOWED=NO`. The built Info plist has an empty `GIDClientID` when the setting is unset. |
| Tests | New `Tests/CalendarSplit.swift` passed: account classification and overrides, client ID validation including an unexpanded setting, the authorize URL, reply parsing (code, declined, state mismatch, wrong scheme, missing code) and granular-consent detection. `SubscriptionAuth` gained host ID cases and passed. The ten existing Swift suites passed. |

**Not verified.** No Google sign-in, Calendar MCP call, EventKit account split on a device, or UI walkthrough took place. Whether Google's Calendar MCP accepts a personal-mode iOS client from an app, and how a renamed Google account appears in EventKit, are unknown. Google Calendar writes have the generic MCP receipt, not an independent readback. No release gate advanced.

---

# Afterthought 0.4 · subscription sign-in for Memo · 14 December 2026

Settings → Intelligence now offers subscriptions next to API keys. The evidence and the rejected routes are in [the provider study](research/2026-12-12-technical-afterthought/providers.md#subscription-access-recheck-14-december-2026). No schema or export change. Provider choices are stored as before, and two cases were added to the provider enum.

- **ChatGPT plan.** Continue with ChatGPT uses OpenAI's documented open-source plan-usage flow (`App/Core/PlanAuth.swift`, `App/Intelligence/Subscriptions.swift`). The first sign-in registers through `dynamic_agent_client`, and later sign-ins reuse the issued client ID. Each attempt gets a fresh PKCE verifier, state and nonce. The sign-in sheet is an ephemeral `ASWebAuthenticationSession`, and the reply goes to a one-shot listener on `127.0.0.1:1455` that accepts loopback connections only. The ID token is checked for issuer, audience, expiry and nonce, and its RS256 signature is checked against the issuer's JWKS from discovery. Tokens stay in the device-only Keychain. Refreshes are serialized and rotate the refresh token. Sign-out revokes the refresh token at the discovered endpoint. Inference uses streaming Responses with `store: false`, sends Memo's prompt as `instructions`, sends non-strict function tools, and counts only `response.completed` as success. If plan usage rejects tools, the request is retried once without them. Usage-limit, eligibility and availability errors stop the request with OpenAI's wording and never fall back to paid billing. The interface follows OpenAI's guidelines: "Continue with ChatGPT", a one-time welcome alert, "Using ChatGPT plan" under Memo, plus Manage usage and Learn more links. Declined plan usage keeps the sign-in and offers to ask again.
- **Ollama Cloud.** Uses an Ollama account key at `https://ollama.com/v1`. Pro and Max include monthly usage credits.
- **OpenRouter sign-in.** PKCE through `localhost:3000` creates a key owned by the user and billed to their OpenRouter credits. Pasting a key still works.
- **Copy.** The old footer said subscriptions don't apply. It now names which ones work. The Anthropic option notes that Max, Ultra and Team monthly API credits can cover a Console key.

| Check | Observed |
| --- | --- |
| Builds | Debug for generic iOS Simulator and Release for generic iOS succeeded, with `CODE_SIGNING_ALLOWED=NO` set for the command only. The new files build without warnings. |
| New `Tests/SubscriptionAuth.swift` | Passed. It covers PKCE against an openssl-computed value and the authorize parameters for registration and reauthorization. It also covers callback parsing (wrong path, state mismatch, missing state, declined consent, missing issued ID), form encoding, and refresh without scope or the registration client. On sessions, it checks token rotation and confirms that identity without plan scope grants nothing. For ID tokens, it checks each rejected claim, then RS256 verification against a locally generated key encoded the app's way, including tampered claims. It also covers the plan error mapping, the Responses fold (deltas, tool calls from completion, failure, incomplete) and OpenRouter's start and exchange. All data is synthetic. |
| Existing standalone tests | Recovery, Deterministic, Everyday, DriveRecovery, Conversations, RecordingSyncTests, PeopleLookup, MemoryScanTests, LibraryPerformance and Backup passed. |

**Not verified.** No ChatGPT, Ollama or OpenRouter account was used, and no live request was sent. The simulator UI was not opened because simulator access was not granted in this session. Several points remain unknown. First, whether a closed-source app is eligible for dynamic registration: OpenAI says plan usage is "available to all open-source partners and selected private clients". Second, whether the loopback reply reaches the app on a physical iPhone. One forum report says it works with an in-app browser, and another says it does not with external Safari. Third, whether plan usage accepts top-level function tools: the preview notes mention namespaces. Fourth, the exact models listed, and whether OpenRouter accepts a `localhost` callback from iOS Safari. If the loopback reply fails on hardware, the fallback is OpenAI's registered-client native flow with a Universal Link callback, which needs an approved OAuth client and Associated Domains. No release gate advanced.

---

# Afterthought 0.4 · responsiveness and import fixes · 14 December 2026

Implements [the performance plan](plans/README.md) in its priority order, using the [technical audit](plans/technical-audit.md). Version and signing are unchanged. No schema migration: one optional `importKey` field was added to entries, and older rows decode unchanged. Existing recordings, transcripts, backups and the export format are preserved. Exports leave the new field out.

**1 · Launch and drawer.** Signposts (`App/Support/Perf.swift`, Points of Interest) mark launch, return, library reads, skipped reads and saved recordings. They log counts only. The drawer uses a gesture state that resets when the system cancels a swipe, so a half-open drawer can't leave touches disabled. Choosing a destination puts the screen in place without its own push, then closes the drawer over it. The navigation stack is clipped only while the drawer shows, so enlarged toolbar buttons keep their full outline.

**2 · No repeated library reads.** Overlapping launch, activation, unlock and protected-data calls merge into one. The first read runs off the main actor, on a second read-only SQLite connection (`Vault(reading:)`). Home shows nothing rather than an empty-library state until that read finishes, so setup never flashes. On return the app compares `PRAGMA data_version` on its own connection and skips the read when nothing else wrote. Shortcuts and restores still trigger a read. If a local write lands during a background read (detected with `sqlite3_total_changes64`), the app reads again synchronously. Commits and outbox claims update memory in place, so the five-minute speech checkpoint no longer reads every entry again. Conflicts and failures still recover with a full read.

**3 · Screen updates.** Entry lookup, transcript lines by recording, Activity's list, Home's four recent conversations, drawer counts, chats, people and the Library list are cached until their inputs change (`Store+Index.swift`). Progress lines are separate small views. The Library is one ordered list with an ID for every row. Search runs once per query, off the main actor, after a 120 ms pause, and is cancelled when the query changes (`Core/LibrarySearch.swift`). A single matching conversation now stays visible and opens at its matching line.

**4 · Saving separate from transcription.** An import commits the recording, with its source fingerprint, as soon as the protected copy is verified, then returns. One worker transcribes saved recordings from their last checkpoint. Downloads no longer wait for speech, speakers or summaries. Plaud imports no longer depend on the folder watcher's generation. An import the owner started (Plaud start, latest or history, the file picker, a shared file or a recording made here) is a saved batch (`Core/ImportBatch.swift`), tied to one continued-processing request. Its recordings resume at any age. Other recordings keep the one-day automatic resume. If iOS refuses the request, Home says to keep the app open. When background time expires or protected data goes away, work stops, the uncommitted unit is discarded and the task completes once. Pause and Resume keep the batch. Stop leaves saved recordings in the Library to resume one at a time. Automatic Plaud checks never start a batch or ask for background time.

**5 · Home and Settings.** Home shows one "N requests to review" row that links to Activity, plus one import progress line. Requests with no readable title say they need one and can't be approved until they have two or more letters. Settings → NotePin and imports always shows Pause, Resume and Stop for a running import. The cost warning stays visible and the workflow explanation is in a disclosure. Library saves confirm in place and only on success. The playback slider follows the finger, seeks on release and keeps the current play state. Under Reduce Motion, presses dim in place instead of scaling, Activity no longer animates the rows around a change, and setup progress cross-fades. Settings and drawer symbols scale with text, long values stack at accessibility sizes, and memory review actions wrap.

| Check | Observed |
| --- | --- |
| Builds | Debug for generic iOS Simulator and Release for generic iOS succeeded with command-only `CODE_SIGNING_ALLOWED=NO`. There were no warnings in the changed files. |
| Standalone tests | Recovery, Deterministic, Everyday, DriveRecovery, Conversations, RecordingSyncTests, PeopleLookup, MemoryScanTests, Backup with Desktop (Node), PlaudInbox (Python), Benchmark, Ingestion and Long passed. A lower-cost agent ran them on the Mac with synthetic data and `say` audio. |
| New `Tests/LibraryPerformance.swift` | Passed. It checks that the read-only snapshot matches the owner's connection and that data_version is unchanged by the app's own writes and reads but changes after another connection writes. It also checks the local change counter, title rules, the fingerprint excluded from export, and Library search (single conversation match, passage offsets, index hits, cancellation). For imports it checks batch eligibility at any age, pause, stop, the one-day rule, persistence and settling. |

**Not verified.** Nothing ran on a simulator UI or a physical iPhone in this pass. Launch time, tap latency, hitches, the drawer under real gestures, continued processing in the background, lock and unlock, force-quit, VoiceOver, large text and both appearances need the iPhone 15 Pro checks in [the audit](plans/technical-audit.md#verification-for-a-later-session). The 100 ms and 5 ms targets are untested. The continued-processing identifier is the same one as before. Whether iOS accepts it for a queued batch request is unverified on hardware. Recordings found by automatic checks are transcribed only while the app is active. If a cold launch is still slow with a large library, the next step is the rebuildable metadata table from the audit's schema decision. No release gate advanced.

---

# Afterthought 0.4 · conversations, people and Memo refinement · 14 December 2026

**14 December · One-time transcript review.** Existing transcripts run through local statement extraction on open. Each recording saves its version marker and suggestions in one SQLite transaction. No model calls, audio processing or action evaluation in this pass. Saved correction history and local dismissal fingerprints suppress known rejections. Earlier decisions without a stored record cannot be reconstructed. MemoryScanTests exercised rollback, reopen, deduplication, attribution and decisions using synthetic data. Conversations, Everyday and Recovery passed. Generic iPhone and simulator Debug builds passed with signing disabled for the commands only. No physical library was scanned during development.

**14 December · Voice rechecks and memory review.** See [usage](SETUP.md). Debug builds passed for generic iOS and iOS Simulator with command-only signing disabled. RecordingSyncTests, PeopleLookup, Conversations, Everyday, Recovery and Deterministic passed. A disposable iPhone 17 simulator showed the dark review list and light person detail. A temporary synthetic fixture invoked the answer handler and checked the resulting profile, two mentions and local “Who” reply. The fixture was removed before final builds. No real audio, voice enrollment, account, live writes or physical phone used in this pass. Physical voice matching, gesture interaction, VoiceOver and large-library latency remain unverified. Dismissal hashes and pending voice checks are local preferences cleared on restore and erase. No release gate advanced.

**14 December · [Automatic Plaud ingestion](research/NOTEPIN-LIVE.md).** This later pass used live CLI and hosted MCP reads with existing recordings. Generic simulator and iPhone builds passed. The signed phone, new recording and minute-balance gates remain open. Earlier evidence below predates this work.

This pass refined the existing app rather than redesigning it. Everything below ran on the Mac and the iPhone 17 simulator (iOS 27.0) with synthetic audio. No physical iPhone, NotePin, account, paid provider or external write was used. The Xcode project file, signing and version (0.4 (5)) are unchanged.

## First-run introduction · 14 December 2026

Before this, a new install opened straight to Home with no setup. Now a first launch with an empty library shows a six-step introduction (`App/Views/Intro.swift`, motion primitives in `App/Design/Expressive.swift`). The steps are welcome, a simulated request demo, name, the NotePin folder, an optional voice sample, and a summary. Every step except welcome can be skipped, and "Skip setup" goes straight to the summary. People with an existing library never see it. A backup restore can start from the welcome step. Settings → Replay introduction shows it again. Permissions are asked in context only: the microphone when a voice sample starts, and the folder through the system picker. The demo sends nothing. Its card says so, and approval there touches no outbox. Under Reduce Motion every flourish becomes a fade and the demo shows its final state. Navigation chrome stops scaling at xxLarge, with the large content viewer above that. Folder names now show "On My iPhone" instead of "File Provider Storage".

Simulator (iPhone 17, iOS 27.0) observations, all with synthetic data:
- A full walk-through in dark mode.
- The folder picker into a real On My iPhone folder.
- Skip setup.
- Relaunch persistence.
- Replay from Settings.
- Light mode.
- Reduce Motion.
- The largest accessibility text size.

The voice sample was not recorded, because the simulator microphone would capture real room audio. The physical-iPhone microphone permission, enrollment from the introduction and the haptics remain unverified. The Release build for generic iOS succeeded with code signing disabled. Core code is unchanged, so the standalone tests were not rerun.

## What changed

- **Conversations inside recordings.** Each transcript is split into titled conversations: time ranges over the original recording, never copies or cuts. Boundaries come from pauses, changes of vocabulary and changes of speakers, and a silence of two minutes or more always starts a new one. Titles and one- or two-sentence summaries come from Apple's on-device model with guided generation. A title must use words from the transcript, otherwise the app shows "Conversation at m:ss". The owner can rename, merge with the next one, start a new conversation at any line, or reorganize. Owner edits are never overwritten. The Library lists conversations under their recording. Home shows recent conversations. Search covers titles and summaries. Topics are a new SQLite table (schema 3, additive migration) and are included in encrypted backups, restore and the readable export.
- **People.** People are a view over existing data: named transcript speakers, optional voice profiles and memories about them. There is no separate contact record. Each person has their conversations, search by title or exact quote, confirmed facts and "Ask Memo about…". That opens a chat that says what Memo will use and offers plain questions. Rename, merge and remove are in the person's menu. Removing someone marks their lines "Unidentified" and deletes their memories and voice. Nothing is inferred about personality, feelings or relationships.
- **Speakers.** Tap a speaker label to see sample lines and choose Me, a known person or someone new. This applies to that recording only. Recognizing a voice next time is a separate, explicit toggle. Any single line can be reassigned ("Who said this?"). Within one recording the diarizer can no longer fold two different clusters into one name. The owner's lines read "You". Summaries written before naming are updated to the new name. A voice match only labels a transcript and never grants authority.
- **Memory accuracy.** Every memory records its basis: told by you, heard from you, heard in a recording with the speaker not identified, heard from a named person, or Memo's reading of a recording. Memory review shows the basis and links to the exact passage. Unattributed suggestions offer "It was me" and "Not me". Spoken memory extraction rejects reported speech, quotations, hypotheticals, hedges, obvious sarcasm, questions, outdated statements ("used to", "no longer") and short fragments. In speech, "remember that…" requires the request phrase. Statements by a named person become suggestions about that person, never about the owner. Lines from anonymous speakers produce no memories. Naming a speaker withdraws suggestions that relied on the old label.
- **Memo.** The chat prompt now asks Memo to lead with the answer and cite sources. Evidence is weighted: confirmed memories first, then attributed transcript lines, then machine summaries. Memo asks one precise question when evidence is missing, treats text in data as information rather than instructions, and never claims a change happened. In a chat about a person it reports only what was said. Context is deduplicated and the profile is smaller on the on-device model. All model instructions now live in `App/Core/Prompts.swift`. Approval, outbox and readback verification paths were not changed.
- **Requests.** "Mr.", "Dr." and similar no longer cut a request short ("Email Mr. Patel…" instead of "Email Mr"). A request split across recognizer segments produces one suggestion, not two.
- **Transcription.** Apple speech remains the only engine. See [the comparison](research/TRANSCRIPTION.md). The recognizer now receives the request phrase and confirmed names as vocabulary. Settings → Transcription explains the engine, its status and the trade-off.
- **Navigation and settings.** The drawer is New chat, Library, People, Memory, Activity and Apps. NotePin moved to Settings → Recordings. Settings is grouped as Recordings (NotePin and imports, Transcription, Speaker recognition), Memo (AI model, Connected apps, Automations), Privacy and data, and Appearance. Library swipe-to-delete now asks for confirmation. Home's greeting is smaller. The Library no longer repeats conversation titles that are listed right below their recording.

## Verification

| Check | Observed |
| --- | --- |
| Standalone tests | Recovery, Deterministic, Everyday, DriveRecovery, Backup, Desktop (Node), PlaudInbox (Python), Benchmark, Ingestion and Long passed unchanged. The new `Tests/Conversations.swift` passed. It covers segmentation into three known parts, grounding, relabelling, the memory filters (quotes, hypotheticals, sarcasm, "used to", questions, fragments, the spoken command), third-person conversion, abbreviation-safe request titles, split-request dedupe, topic and memory basis round trips through encrypted backup and readable export, and a schema 2 → 3 upgrade. |
| Mac speech and speakers | Real Apple SpeechAnalyzer processed 254 s of synthetic three-voice audio in about 2 s. The segmenter found the four scripted conversations. FluidAudio separated the female voice and merged the two male system voices. Parakeet was benchmarked but not adopted ([details](research/TRANSCRIPTION.md)). |
| On-device model | FoundationModels was available on the Mac and the simulator. It produced grounded titles ("App project language choice", "Hiking plans", "Driver's license renewal") and short summaries. One title failed grounding and fell back to "Conversation at 0:00". Summaries occasionally lowercase month and weekday names, which the app now fixes. A person-focused question returned a cited three-point answer. |
| Simulator walkthrough | In dark mode: Home, Library, recording and conversation views, the speaker sheet (Me, someone new), per-line reassignment, People, the person view with quote search, Ask Memo about a person, Settings and Transcription. Home, Library and Settings were also checked in light mode. Home was checked at accessibility text size, where it reflowed. VoiceOver was not exercised beyond labels set in code. |
| Device build | Release for generic iOS with `CODE_SIGNING_ALLOWED=NO` built successfully. No IPA was exported. |

## Known limits

- Diarization quality on real NotePin audio is unknown. Similar voices can share a label. The per-line correction is the fallback. The speaker gate in [PLAN](PLAN.md) is unchanged.
- Small on-device summaries can still misattribute who said what. They are labelled "written by Memo", and memories derived from them are marked as Memo's reading.
- Segmentation thresholds were tuned on one synthetic script. Very long real recordings (four hours, many short exchanges) have not been tried.
- Conversations are stored per recording. Splitting a recording at a line changes only the time ranges, never the audio.
- No gate advanced. Physical phone, NotePin and real-recording checks are still required.

---

# Afterthought 0.4 · personal evaluation · 13 December 2026

**Start with [backup and recovery](BACKUP.md).** The encrypted copy must leave the app and the key must be kept separately. The [0.4 unsigned IPA](Builds/Afterthought-0.4-unsigned.ipa) includes Files delivery and manual export. Direct Drive requires a separate build configured with an iOS OAuth client. No account was connected, private data uploaded, subscription changed or release published. No physical phone, NotePin or Windows machine was used.

## Decisions and remaining risk

- Keep Afterthought local on iPhone. The previous seven-day purge could remove the only recording. No timer now deletes audio. After processing, a separate download, matching SHA-256 and explicit owner confirmation can release an imported copy. Preserve the filename, hash, Plaud reference and timestamps. Byte-identical manual imports reconnect missing playback. The owner establishes Plaud provenance. An export alone cannot prove account availability. Re-encoded originals may not match. The watched folder remains foreground-only.
- Backups are opt-in. Keep a sealed recovery file eligible for native backup and deliver separate versioned copies through a chosen folder or a configured direct Drive build. Desktop copies work independently of the phone. Restore requires an empty library and a saved key, or a trusted legacy JSON export. Recovery never restores executable history, access grants or voice profiles. Prior backups retain historical data until removed. See the [format and policy](BACKUP.md) for exclusions, retention, size limits and recovery without the app.
- Memo recommends on-device processing, keeps other providers behind an explicit choice, labels summaries that cover only the opening, supports local confirmed-memory search, and rejects incomplete streams. App search is local until the owner chooses public registry lookup. Direct automation rejects quoted or questioning input and caps each rule at five a day. Recording rules remain review or preview only. Switching a computer endpoint clears sharing. Assistant replies now track supplied context for source deletion even if no citation was displayed.
- Message and memory saves no longer decode every transcript. Conversation deletion uses one transaction. SQLite schema 2 adds WAL and transactional change tracking. Snapshot reading is incremental. Startup and some entry mutations still load the full library, large text queries still scan in memory, and backups are full compressed snapshots. Long-term capacity, latency, energy, storage cost and independent cryptographic review remain open. Never assume multi-decade performance from the small fixtures.

## Verification

| Check | Observed |
| --- | --- |
| Mac recovery | Recovery ran first. Lost TickTick reply, stale and ambiguous cases and 45 restart combinations passed. Deterministic and Everyday passed, including quoted-question rejects and local memory search parsing. Plaud CLI double passed. Synthetic Mac speech import and scan produced an Essay review. |
| Archive and migration | Swift Backup fixture with 1,801 spans, linked note, memory revision, chat, rule and 18 task/action rows. Wrong keys, late corruption, missing final frame, short input, trailing bytes and newer manifests rejected. Transaction rollback left no partial records or search hits. Reopen preserved links and search. Refused nonempty restore, disabled rules, rejected archived claims. Legacy v2 JSON and simulated SQLite v1 upgrade passed. Newer SQLite version refused. Tested retention selection, interrupted copy, repeat delivery and audio release eligibility. |
| Transport | DriveRecovery used a deterministic transport double. Lost successful PUT recovered with one upload. Wrong checksum refused. No actual OAuth, Google API or remote write. Node.js 26.13.1 on macOS copied the Swift fixture, rejected truncation and wrong keys, preserved the copy after source removal and decrypted it independently into JSON Lines. Windows, NTFS, PowerShell and Task Scheduler remain untested. |
| Simulator | An isolated temporary test build called the store directly on iPhone 17, iOS 26.5. Fresh launch exposed a Keychain cleanup dependency, which was removed. A simulator-signed harness saved a synthetic key, created a local snapshot and verified a separate app-local folder copy. Resource flags showed the live directory excluded and the sealed file eligible. Uninstalled and reinstalled on that disposable simulator, supplied only the synthetic archive and known synthetic key, recovered one note and one memory with one uncertain task inactive and zero live actions after drain. This simulated the restored file, not an Apple backup service. [Screens](Screenshots/0.4) show the harness backup view in both appearances and final Debug home after installation over the restored library. SQLite integrity returned ok with one memory and zero queued/checking rows. Key entry, VoiceOver, Dynamic Type and the external Files picker were not exercised end to end. |
| Release | Xcode 27.1, SDK 27.1, iOS 26+, pinned FluidAudio 0.18.7. Debug simulator and unsigned arm64 Release successful. Version 0.4 (5), 13,551,318 bytes, ZIP integrity passed, no signature or embedded profile. No matching fixture switches or common key patterns in the app executable. SHA-256 `dc39af580abb13e349eed922ea24064f27a433ec09bb64fc1fc20c769725fd7e`. No Feather install or signing test. |

**Next verification.** Start with a disposable library on a signed phone. Exercise a real external Files picker, cancellation and lock during upload/restore, full disk, offline restart, independently downloaded restore and native backup. With specific approval, test direct Drive callback, refresh, revoked access, interruption, rotation and restoration from a Windows copy. Check the Windows task across sign-in, sleep, offline Drive and delayed delivery. Test the original NotePin against a fresh web export and the same file after reattachment. Keep the existing speech, speaker, provider and live destination gates in [PLAN](PLAN.md). No gate advanced.

## Design handoff

Keep the Memo home, navigation, existing dark/light palettes and single recording detail. Give Backups a visible distinction between a local copy, folder readback and remote verification. Put recovery key confirmation, restoration before first import and an actionable failure state through a one-handed accessibility review. Keep offline playback recovery beside the transcript. Preserve one recommended AI route, independent off-device consent, optional providers and explicit registry search. Distinguish historic receipts from inactive unresolved requests. Test with long folder names, large text, VoiceOver, Reduce Motion and a visible keyboard. No cosmetic redesign was attempted.

---

# Afterthought 0.3.1 · personal iPhone evaluation

## Update · 13 December 2026

This update supersedes the 0.3 build details below. The [personal setup guide](SETUP.md) combines the remaining steps. No physical iPhone, NotePin, Plaud account, paid provider or external write was used.

- The public FluidAudio speaker models downloaded to the Mac at `~/Library/Application Support/FluidAudio/Models/speaker-diarization` (13 MB on disk). With synthetic system voices, a Mac harness using a copy of the current voice engine produced 256-element enrollment vectors. Two held-out utterances matched their corresponding enrolled voice, with cosine similarities of 0.902 and 0.935. In a 33-second mixed recording, six segments had the expected label and one final segment remained unknown. The temporary harness at `/private/tmp/voiceharness` uses stubs and hardcoded paths and may drift from the app. This does not establish performance with people, cross-day samples, overlapping voices, replay or on an iPhone. The iPhone downloads its own models.
- Diarization now starts with a fresh manager for each recording to avoid carrying speaker state across files. A different person with the owner's display name can no longer overwrite the owner voice profile. Dismissing the enrollment sheet discards the temporary sample. The engine compiled and ran in the Mac synthetic harness. The enrollment sheet cleanup and profile selection have not been exercised on a physical device.
- Switching back to a saved custom AI provider retains its key. Editing that endpoint clears the key and sharing selections. Connection checks require a valid address and required key. On the simulator the custom provider form showed Save and Check connection disabled for incomplete settings. Full Keychain profile-switching and live inference remain untested.
- NotePin setup now offers direct audio import, explicit export steps and links to Plaud's help. Plaud MCP's cloud and generated-content requirements are clearer. The optional Mac helper passed its offline baseline, malformed data, incomplete download and retry tests. It has not been run against an account. The [transfer guide](research/NOTEPIN-INBOX.md) retains the authorization and untranscribed-audio gates.
- Recovery, Deterministic and Everyday standalone tests passed. Both Apple speech paths and import/request extraction passed with a short synthetic clip on the Mac. The date test now accounts for NSDataDetector resolving relative dates from the system clock. The simulator build launched on iOS 26.5. The older 0.3 walkthrough results below remain historical.
- Xcode 27.1 built Debug for simulator and unsigned Release for arm64 iPhone using FluidAudio 0.18.7. [0.3.1 IPA](Builds/Afterthought-0.3.1-unsigned.ipa) is build 4, minimum iOS 26, 13,325,972 bytes, with no code signature, embedded provisioning profile or Debug fixture switches. ZIP integrity passed. SHA-256 `f36efc1b811717ec10cb3e8ea88002074d73e82f3199b5d46ad26c19872d0c79`. Installation, upgrade and signing remain untested.

Remaining priorities are physical installation and data continuity, real NotePin export and folder delivery, on-device speaker enrollment and accuracy, and a separately authorized provider and integration test. Keep originals and independently check important external actions. Automated Plaud extraction remains a verification gate, not an enabled service.

---

## Archived 0.3 · personal iPhone evaluation

This section supersedes 0.2 below. The old results are historical. This pass used synthetic data, public documentation, a Mac and a fresh iPhone 17 simulator. No physical phone, Plaud account, external tool write, purchase or publication.

## What changed

| Before | After | Why |
| --- | --- | --- |
| Four required setup pages, name gate, generic starter questions | Open Memo directly with NotePin setup, import, task entry and a no-write example | Make the first recording and first useful result obvious. |
| Orange accent, disabled new chat, title behind toolbar buttons, disappearing Activity | Black and blue, unchanged icon, contextual Library or new conversation, stable Activity, model picker under Memo | Keep destinations predictable and make status easy to find. |
| Import on launch, failed listings treated as empty, unreliable seen flags | Folder observation, activation check, explicit pause, deferred counts, protected copy and digest checks | Reduce manual work while distinguishing folder and device state. |
| Generated memory could be confirmed by a keyword. Span links opened a missing recording | Local saves, reviewed follow-up corrections, confirmed-only memory retrieval, timestamp links, linked notes | Keep source and correction visible. |
| Sharing off still exposed search tools and history. Selecting an unfinished provider changed the active model | New off-device choices start without sharing. Context gates history, prefetch and tools. Explicit Save, remembered settings, bounded rounds, stop control | Keep consent and cost predictable. |
| Generic tools could self-identify as safe reads. Some retries could resubmit uncertain writes | Ask or Off, exact argument review, definition refresh, short approval, no blind retry. Stronger EventKit checks | Keep permissions independent of model output and server claims. |

The recording engine now propagates stalled conversion and decode failures. A completed speech pass stays pending until its request scan commits. Recorded automation remains preview or review only. Optional voice estimates need calibration. Personal task creation from ordinary chat still requires review except under an enabled matching direct rule.

## Verification and limits

- Xcode 27.1 built Debug for Simulator and Release for arm64 iPhone with the iOS 27.1 SDK, minimum iOS 26.0, FluidAudio pinned to 0.18.7. [Feather input](Builds/Afterthought-0.3-unsigned.ipa) is 0.3 (3), 13,318,196 bytes. ZIP integrity passed. No embedded profile, code signature, fixture switches or common key patterns found in the Release checks. SHA-256 `cb92a924287f2540df4b3ff877254cd2e0d302054f40a58dcad81f7dab8edf8a`. Signing, installation and upgrade on a phone are untested.
- Mac standalone Recovery ran first, including lost-response recovery, 45 restart cases and stale claims. Deterministic, Everyday and the offline Mac CLI double passed. Speech and dictation each completed a synthetic 3.45-second clip on the Mac. No long-run performance claim.
- [Simulator captures](Screenshots/0.3) cover iterations of the iOS 26.5 evaluation build. Observed a new 6.68-second AIFF arriving while open, one persisted recording, three fixture spans and one review. A second filename with identical bytes produced no second request. Used an app-local test directory and injected transcript. This does not validate an external Files bookmark, physical speech or iCloud delivery.
- On the final Debug build after relaunch, local search for “charger” returned the quote and opened the highlighted 0:03 passage. Deleting the recording replaced that answer with a source-deleted notice. After another relaunch the database contained no recording or transcript spans despite both files remaining in the test inbox. This check covers unchanged files in that directory.
- Walked through memory creation, correction approval and updated recall, memory suggestion → exact transcript line, reminder draft, request review, local simulator Reminders approval and verified receipt. Calendar permission was denied. That run exposed a redundant prompt, which led to requesting only the relevant permission on approval. The provider picker, directory and both appearances were rendered. No live provider or MCP grant was used. An on-device general chat turn on this simulator failed before local reminder routing was expanded. Generative answer quality remains unverified.
- Scope intentionally limited. No seamless NotePin-to-iPhone feed, guaranteed background schedule, direct consumer subscription sign-in, universal post-write verification, calibrated voice identity, full transcript revision workflow, encrypted backup restore or hard spend cap. A model can still be wrong. Historical user messages and independent copies aren’t a deletion target when removing a memory. Deleting a recording removes its linked notes and sole-source memories. Keep a separate copy of anything you need.

The [transfer and design notes](research/NOTEPIN-INBOX.md) explain the supported handoff, optional Mac experiment and sources behind the interaction and provider decisions.

## Prioritized handoff for Luna or Terra

1. On a separately signed iPhone test install verify upgrade, database and Keychain continuity, Face ID, protected-data lock during a scan, interrupted capture, and background cancellation. Verify the single Reminders permission prompt on fresh state. Revoke access between approval and dispatch.
2. With the original NotePin, follow [the hardware and authorization gates](research/NOTEPIN-INBOX.md). Compare timestamps and minutes on untranscribed exports, iCloud eviction, folder switching, airplane mode, restart and one long recording. Never enable automated cloud extraction without Plaud clearance.
3. Run the remaining correction/deletion and stale tool-schema cases with synthetic accounts or doubles. Check the largest Dynamic Type, software keyboard, Reduce Motion and VoiceOver on the phone. With separate authorization, test one real OAuth service, a disposable TickTick list and one chosen provider. Measure actual tokens, interrupt streams and verify no private context is sent when sharing is off.
4. Test the optional speaker download, cross-day samples, false matches and replay. Preserve review-only recording rules. Measure long-run memory, battery, interruption recovery and actual recall before adding background work.

---

## Archived baseline · 0.2 · 12 December 2026

**Personal evaluation build.** The plan describes the intended product; this file records what exists and how it was checked. No personal account, signing identity, physical iPhone, NotePin or private data was used. Every check below ran on a Mac with Xcode 27.1 or in the iPhone 17 simulator (iOS 27.0) with synthetic data.

## What 0.2 is

One SwiftUI app. Memo is the home screen: a conversation with your library, connected apps and memory, with approvals inline. A side drawer holds Library, Memory, Apps and conversations; Settings sits at the bottom. Dark is the default whatever the system setting; Light only when chosen in Settings → Appearance.

| Area | As built |
|---|---|
| Recordings | Import MP3, WAV, M4A or AIFF from Files, open-in from the Plaud app, a watched folder, or record in the app. SHA-256 duplicate check, protected storage, five-minute restart points, Apple SpeechAnalyzer with the dictation model as fallback. On-device titles and summaries when Apple Intelligence is available. Timestamped transcript with playback, search hits shown with their line. |
| Memo chat | Hybrid retrieval: SQLite FTS5 (BM25, stopwords removed) fused by reciprocal rank with NLEmbedding vectors; confirmed memories ranked up. Calendar and reminder questions read the data first. Answers keep only the sources they cite, renumbered. Explicit “remember that …” saves without a model. Any change Memo proposes appears as an approval card whose text the app writes, never the model. |
| Intelligence | On this iPhone (Foundation Models), Apple Private Cloud Compute, your computer (Ollama or LM Studio, OpenAI-compatible), OpenRouter, OpenAI, Anthropic, any compatible endpoint. Keys in the device-only Keychain. Context sharing is off by default for third-party clouds and on for Apple and your own computer. Ollama “cloud” models are labelled and never auto-selected. Reasoning models that return an empty turn get one plain retry without tools; the last tool round has no tools. |
| Memory | Suggestions from transcripts and chat need a Keep; explicit statements are saved confirmed. Every memory keeps its quote and source, edit history, correction and forget. Memo’s own edits to memory go through approval. |
| Apps | Curated catalog (Calendar and Reminders, Activepieces, Zapier, n8n, Todoist, TickTick, Notion, Linear, Asana, ClickUp, Plaud, Granola, Jira and Confluence, GitHub, Hugging Face, Sentry) plus search of the official MCP Registry and any server by address. MCP Streamable HTTP with OAuth 2.1, PKCE and dynamic client registration; no client secret is embedded. Every tool is classified Reads / Makes changes / Sends, deletes or shares from its name, and annotations can only raise risk. Per-tool Allow / Ask / Off; a tool whose definition changes after you allowed it is held until you review it again. |
| Actions | All writes go through the SQLite outbox: claim before I/O, readback to verify, ambiguous results go to “Needs verification” and are never replayed blindly. Calendar and Reminders writes carry a marker (“Added by Memo · Memo-<id>”), so a retry finds the earlier write instead of duplicating it. Dates the owner speaks (“Friday at 9am”) override the model’s date arithmetic; events without a sensible end get 30 minutes. |
| Automations | Hands-free rules: phrase, destination, sources (chat, Siri and Shortcuts, recorded here, imported), Ask first / Preview / Automatic, owner voice only, daily cap, maximum age. A deterministic gate turns anything uncertain into a review; imported recordings never run automatically. Rules can be proposed from chat and must be approved. |
| Voices | Optional on-device speaker labelling and owner enrolment through FluidAudio 0.18.7 (Apache-2.0), downloaded on first use (about 30 MB). Voice matches label speakers; they never authorise anything. |
| Privacy | Database and audio use file protection and are excluded from backup. Optional Face ID, app-switcher cover, audio retention (default 7 days), JSON export, full erase. |

The persisted outbox state for a verified action is still the string “Verified in TickTick” for every connector; the UI maps it. Changing it needs a migration.

## Verified

- **Builds.** Debug simulator and unsigned Release for `generic/platform=iOS` succeed with no warnings from app code. `Builds/Afterthought-0.2-unsigned.ipa` (13.2 MB): version 0.2 (2), minimum iOS 26.0, `codesign` reports not signed. The Release binary does not contain the DEBUG fixture hook and has no key-shaped strings.
- **Standalone tests on Mac** (commands in the README), all passing:
  - `Recovery`: lost TickTick reply after remote creation, 45 restart/reply/visibility combinations, stale claim, ambiguous lookup, deadline mismatch, note revision and delete, direct-rule negatives, split-sentence cue.
  - `Deterministic` (new): explicit facts, calendar windows, citation keeping and renumbering, spoken-date override (Friday from Saturday 12 Dec 2026 → 18 Dec), 30-minute event repair, cloud-model detection, list rendering, registry query variants, stopword search against a real SQLite index, tool label shortening, risk classification, request parsing (capitalisation kept), and every branch of the hands-free rule gate.
  - `Benchmark`, `Ingestion`, `Long` with synthetic `say` audio: SpeechAnalyzer 0.43 s and dictation 0.27 s for a 3.5 s clip; ingestion produced one review titled “Essay”.
- **Simulator, by hand, with screenshots in [Screenshots](Screenshots):** onboarding; home empty and with content; drawer; recording import and detail (DEBUG fixture transcript); delete with cascade and re-import; memory suggestions and Keep; cited chat answers (on-device model); Settings, home, Apps, event approval and calendar answer in Light; Intelligence; Automations list and rule editor; Library search with the matching line and the “No matches” state; accessibility XXL Dynamic Type on home.
- **Actions, end to end in the simulator** with Calendar and Reminders access granted: reminder and event created from chat, approved, written and read back as verified; a crash during reminder readback recovered to “Needs verification”, and Try again verified the original without a duplicate (one row per action in SQLite, one event in Calendar).
- **Live, read-only external calls:** MCP Registry search (from the app and curl); Hugging Face MCP connected without an account, listed 3 read tools, permissions sheet shown, connection kept after restart. No tool was run against an external service.
- **Local model:** chat through Ollama on this Mac (`qwen3.5:9b`) answered from library context; a reminder request produced an approval card. The empty-turn retry was observed working. Requests were inspected through a local logging proxy; nothing left the machine.

## Simulated or not verified

- Speech recognition does not run in the simulator (no speech assets); recording detail used the DEBUG-only `AFTERTHOUGHT_FIXTURE_TRANSCRIPT` hook. Transcription itself was verified on the Mac only.
- Not opened in this pass: Activity, Memory detail editing, onboarding on a fresh install after these changes, VoiceOver navigation, reduced motion, keyboard-only use.
- Voices: speaker models were not downloaded (needs your approval for the ~30 MB download), so diarization and enrolment are untested.
- OAuth sign-in was not exercised against any real service; no MCP write tool has been run. Activepieces, Zapier and n8n were not connected.
- TickTick live delivery remains untested (no token used).
- “Next Tuesday” said on a Saturday resolves to the Tuesday after the coming one (system date detector). The approval card shows the date for correction.

## Physical and account gates still open

1. **Install on your iPhone.** Sign the IPA with your own profile (for example in Feather), then check launch, update over 0.1, Keychain continuity, Face ID and Shortcuts.
2. **Original NotePin.** Export a consented recording from the Plaud app to Files or share it to Afterthought; check timestamps, offline transcription after Apple’s speech assets install, and battery for a one-hour file.
3. **Speaker labels.** Allow the FluidAudio download, enrol your voice on one day and test on another, with consent from anyone recorded.
4. **Connected services.** One OAuth service (for example Todoist or Notion), one automation hub (Activepieces self-hosted is free) and a private TickTick test list, each with a disposable test destination, verifying the receipt in the real app.
5. **Your computer.** Ollama or LM Studio on the same Wi-Fi with network access enabled, address entered in Settings → Intelligence.

Record results against [PLAN.md](PLAN.md). Treat these as required before relying on this build for deadlines or sensitive material.
