# Usefulness pass · progress

Brief: `prompts/usefulness-pass.md`. Role: `prompts/direction.md`. Branch: `usefulness-pass`, local only. Re-read both after compaction.

## Done (23 Dec)
- Role chosen and written. Prompt-audit edits to AGENTS.md and HANDOFF.md committed first, on their own.
- Messy library (43 recordings, 15 held out), seven further banks, baselines. Scores: `evals/messy/README.md`.
- Finds rewritten, with one-tap dismissal, one a day, and an optional model that may only pick.
- Answers: search by title, speaker, date and other words; honest when nothing matched.
- Connections: Plaud import, single token refresh, true states, 24-hour approvals, `Tests/ConnectionTests.swift` covers every failure in the brief.
- One screen. Drawer, briefing, follow-ups, memory quizzes, app directory and their code removed.
- Walks on the iOS 27 Simulator: one question, nothing in mind, two weeks away, first run, dismissal, a reminder added to the Simulator's own Reminders; light, dark and the largest text.

- Fresh review one found three serious problems: "coming up" missed a dated signing, a date showed no basis, and answer cards buried the line. All three fixed. The second found one, an exam date stated too surely, also fixed.
- Library written by the old code opens in the new code and in the app, with every record kept.
- Motion pass: eight fixes plus a way out of search, checked from recordings (`research/2026-12-23-fluid-motion.md`).
- Apps can be added again, from Settings and the + menu; Parakeet Multilingual removed (`research/2026-12-23-finding-your-way.md`).
- Owner's questionnaire answers built: four tabs, titles and summaries, people as projects, a suggestions list, requests that act. See the top of `STATUS.md`.
- Owner's real examples traced to causes. Insights now come from whole recordings and context; music marked, voices remembered, gentler splitting, Saved removed (`research/2026-12-23-understanding-not-rules.md`).

## Learned
- Word rules choosing and a model checking seven lines either side can't tell what matters. Give the model the whole recording and what is known about the owner, and let code check only facts.
- A better prompt changes nothing for results already saved. Redo them.
- One screen was too bare. Things the owner visits belong in tabs; Settings is for what rarely changes.
- Screenshots hide bad motion. Record the screen, read the frames, and interrupt every movement.
- The same question could give different moments after a relaunch: a dictionary's order decided it. Found only by running the same eval several times.
- Cards of one line either side lose about one answer in seven. Six lines lose almost none and are half as tall.
- Tuning-set scores near 100% meant little. Two banks scored before tuning gave 62% each. Always write a fresh bank before believing a rule.
- Rules can tell that something was asked, not whether anyone would care a day later. That judgement is where a model helps most.
- Requests ending in "?" were missed because the rules had been tuned on text without punctuation. Rules now ignore punctuation.
- Most wrong answers come from search missing the passage, not from the model.
- "One find per visit" still felt like a queue when the app was opened twice, so it is one a day.

- Deleting a Core ML model leaves a prepared copy in the app's cache that can be larger than the download. Clear both.
- A model that fails off screen has often only been refused the chip. Wait for the owner rather than finishing with a worse one.

- Reprocess all fetches missing audio from Plaud and resumes after interruptions. Plaud audio stays seven days. A maintenance action that skips nearly everything is broken, even when each skip is correct.

- Plaud audio is kept as a smaller copy instead of expiring after seven days. Settings › Audio separates recordings with audio from transcript only.

## Next
- On the iPhone: does Nano keep going in the background, and how fast and warm is it?
- Watch titles, summaries and suggestions from a real cloud model on the real library.
- Retake the README's picture of Home.
- Try it on the real library with the owner's approval: Plaud sign-in and import, then a week of finds.
- Answers without a cloud model are the weakest part.
- Models on your own computer through stock Ollama cut long prompts to about 2,000 tokens. Known since 19 Dec, not fixed.
