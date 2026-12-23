# Afterthought: find where it's useful, and make that part good

First, save this brief word for word to prompts/usefulness-pass.md. Re-read it after any context compaction.

## Why
Afterthought is my iOS app for the conversations my Plaud NotePin records. Right now it isn't working for me. It feels unpolished, the connections are unreliable, the UI is awkward, and the suggestions are inaccurate and unnecessary. An earlier pass (prompts/production-pass.md) closed many tickets without changing that. It scored 35/36 on a synthetic eval built on 5 tidy recordings, but on my real library of 47 messy ones only 11 of 19 answers were good.

I don't know exactly how this app should fit into my life, and I want you to work that out. What I do know:
- I don't trust the recordings and transcripts enough to run my day from them. I won't open the app every morning to read a briefing, and it shouldn't be designed as if I will.
- I'd probably open it now and then: when I want to recall something, or when it has something worth a few seconds.
- Small, occasional insights appeal to me more than a dashboard, a task manager or a feed to keep up with.
- It should ask almost nothing of me. If I ignore it for two weeks, it should still be useful when I come back, with no backlog or guilt.
- One wrong or pointless suggestion costs more trust than several good ones earn.

## My decisions
- You choose the app's role, within the points above. You may restructure navigation, merge or remove screens, and cut features that don't serve that role. Never delete stored data to do it.
- Remote processing and notifications stay off by default, and every external write still needs my approval.
- No live calls to my accounts, and don't touch my iPhone. Prepare those checks for me to approve at the end.
- Commit locally on a new branch. Don't push. AGENTS.md and HANDOFF.md have uncommitted edits from a prompt audit that I want kept. Commit those first, on their own.

## What we already know
Read AGENTS.md, HANDOFF.md, the top entry of STATUS.md, research/2026-12-17-product-review.md and plans/2026-12-19-real-library-fixes.md. The fix plan diagnoses the wrong answers, and most of it is unbuilt. The product review argues for a "daily buddy"; treat that as one opinion, not the goal. SPEC.md, ARCHITECTURE.md and PLAN.md still mention Memo and hands-free rules. Those were removed: recordings only produce suggestions, and I approve each one. Where the docs disagree, AGENTS.md wins. Correct those lines when you update the docs.

The leads below came from reading the code on 23 Dec. Confirm each one before fixing it, and skip any that your chosen direction makes irrelevant.

Suggestions
- Brief.ask (App/Core/Brief.swift) treats any "you should / you have to / can you…" from anyone but me as a request to me, with no check on who was addressed. Run on made-up lines, it turned "You should try the ramen place downtown", "You have to understand how big that stadium was" and "Mom, can you pass the salt please?" into follow-ups. "Let me check something real quick" became a promise.
- Home shows the first three asks and promises from the newest recordings, unranked. I found no way to dismiss or complete one.
- Plaud dates are parsed as ISO 8601 only, and all 45 Plaud recordings had no capture time. Import time stands in, so old recordings look recent and "tomorrow" resolves to the wrong day.
- Memory suggestions from unlabelled speakers read as facts about me.

Answers
- Evidence.gather takes the first 8 recordings that appear in line hits, so one-word lines beat a recording whose title is the topic. Speaker names aren't searchable. Questions about asks and follow-ups never receive the asks and promises already found.

Connections
- Connection.problem is only ever set for Apple access. An MCP app whose sign-in has expired still looks healthy in Apps.
- Store.bearer refreshes OAuth tokens with no single-flight guard and ignores a failed save. Two simultaneous calls could spend a rotating refresh token and sign me out.
- An approved action is blocked if it can't be sent within five minutes, so approving while offline means starting over.
- Apart from Google Calendar, MCP apps are offered to the model only when I type the app's name.
- Every HTTP 429 from the ChatGPT plan reads as "Usage limit reached".

Interface
- The drawer has six destinations plus Settings, and Library, People and Memory overlap. The same request can appear twice on Home. prompts/backlog.json has about 127 open medium and low items. Use it as evidence, not as a to-do list. Many should disappear when a screen is simplified.

## Order of work
1. **Decide what the app is for.** Consider a few genuinely different roles, including much smaller ones than today's app. Test each against an ordinary, imperfect week: some recordings are noise, the transcript is partly wrong, and I open the app twice. Ask what would be worth my few seconds, what stays useful when the transcript has mistakes, and what I'd miss if it were gone. Choose one, write it up in a page or less in prompts/direction.md (the role, when I'd open it, what it shows, what it stops doing, and the strongest argument against it), send me that page, and carry on without waiting.
2. **Measure honestly.** Build a synthetic library shaped like my real one: 40+ recordings with group talk, unlabelled speakers, transcription errors, background media, generic titles, missing dates, long lectures and small talk full of "you should". Label which moments are worth surfacing and what each question's answer is. Keep a third as a held-out set, written by a subagent, that you score but don't read or tune against. Record baselines.
3. **Make what it says worth trusting.** Fix causes, not phrases. Say less, and show nothing rather than something doubtful. Make uncertainty plain in ordinary words, and make it easy to check the original moment. Anything it surfaces can be dismissed in one tap and stays gone. Core behaviour must work without a model. When an allowed model is available, it may filter, rank and phrase.
4. **Make the connections you keep dependable.** Decide which ones the role needs, do those properly, and move the rest out of the way. Importing from Plaud must simply work. Each connection shows its true state, recovers by itself where it safely can, and otherwise offers one clear action. Test with service doubles: expired sign-in, rotated and simultaneous refresh, offline, timeout, 429, 5xx, changed tool, lost reply.
5. **Build one coherent interface around the role.** Decide what each screen is for, and what goes away, before styling. Redesign the first screen, send me before and after screenshots, and carry on without waiting. Then bring the rest to the same standard. It should feel native to iOS 27, calm and fast, with one obvious action per screen, plain words, and considered loading, empty, error and offline states. Be ambitious about quality, not about adding features.
6. **Use it like I would.** On an iOS 27 Simulator with the messy library, try a quick visit with one question, a visit with nothing in mind, and a return after two weeks away. Check light, dark and the largest text size. Fix whatever feels wrong, then go again.

## Subagents
You are the lead. Keep the direction, diagnosis, design decisions, retrieval and suggestion logic, changes to shared files (Store*.swift, Records.swift, Theme.swift) and final judgement for yourself.

To save tokens, give smaller, well-defined tasks to Sonnet 5.6 subagents: set model "sonnet" on every Agent call, with low effort for mechanical work and medium for the rest. Good fits are running builds and test suites and returning only failures, Simulator walks with screenshots, writing fixtures and service doubles, copy and accessibility sweeps, and contained edits to files nobody else is touching.

Subagents start without this conversation, so give each one the goal and why, exact files, what not to touch, the check that proves it's done, and the shape of the reply (a short summary with file:line evidence, no logs). Do it yourself when explaining would take longer than doing, or when it's a single search or edit. Run at most three at once, never two on the same files, and only one xcodebuild and one Simulator at a time, because this Mac is short on memory. Worktree agents start from the default branch and won't see your new commits, so work in this checkout. Check their evidence before relying on it.

## Done means
- On the held-out set, at least 90% of what the app surfaces unprompted is accurate and worth my time, without getting there by hiding nearly everything: at least half of the moments labelled clearly valuable still appear. At least 85% of answers are correct or honestly say they couldn't find it when the answer isn't there. None invents a person, date or event. If you miss a target, report the real number and why. Never adjust labels, tests or thresholds to reach it.
- Every connection you keep has a passing test for each failure above and a visible, recoverable state.
- All three visits in step 6 work with no dead ends, duplicates, clipped text or unexplained waiting, and none depends on my having kept up with the app.
- A fresh Sonnet reviewer who sees only this brief, prompts/direction.md and the screenshots finds no serious problem. Ask it what would make me stop using the app, and whether the app assumes more trust or attention than I said I'd give. Skip style opinions.
- All README test suites pass, Debug and Release build, existing libraries still open, and exports stay compatible.

## How to work
Tell me your plan in a few sentences, then start. Commit in small steps and keep prompts/progress.md current with what's done, what's next and what you learned. Make ordinary product and engineering choices yourself and note the important ones. Ask only if a step is destructive, breaks an AGENTS.md invariant or contradicts "My decisions"; otherwise keep going until everything under "Done means" is met or truly blocked. Remove temporary files, and prefer deleting code to adding layers.

## Final report
Start with what the app is for now, when I'd realistically open it, and what still isn't good enough. Then give before and after scores, key screenshots, what you removed, what was only simulated, and the exact checks that need my phone or accounts. End with the one thing I should try in my first week that would show whether this direction is right. Keep it short and in plain language.
