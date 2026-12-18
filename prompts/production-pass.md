# Afterthought: production pass

This brief is saved at `prompts/production-pass.md`. Re-read it after any context compaction, and point every subagent or workflow agent at it, because they start without this conversation.

## Why this session exists

Afterthought is my iOS app, and Memo is its assistant. Read AGENTS.md, HANDOFF.md, STATUS.md (the top entries) and research/2026-12-17-product-review.md before you change anything. Right now the app feels messy, not production-ready, and not very intelligent. I want it to feel like a polished app from a strong small team: calm, fast and consistent, with an assistant that understands my recordings and my life and surprises me by being useful. Be ambitious. Go past the minimum: handle empty, error, loading, offline and first-run states, and think through every screen, not only the ones you touch first. There is no deadline. Quality matters more than speed.

## What done looks like

1. **Coherent product.** Navigation, copy, spacing, type, motion and components follow one design language across every screen. Use at most one short sentence under a control. Remove anything that exists only to explain the app to itself. Follow SPEC.md's interface rules: no grids of metrics, decorative gradients, filler cards or controls floating over transcripts. Dark and light, Dynamic Type up to the largest accessibility size, VoiceOver, Reduce Motion and 44 pt targets all work.
2. **Production quality.** No crashes, dead ends, placeholder text, debug UI in Release, main-thread stalls or silent failures. Migrations are safe and export stays compatible. Errors say what happened and what to do next.
3. **Intelligence.** Memo gives grounded, cited, specific answers about what I heard, remembers what matters, and offers one useful follow-up when it notices something. Before changing Memo's behavior, build a small synthetic eval set (questions, expected evidence, expected abstentions) and score it. Keep the scores in the repo and report before and after. Pattern shortcuts that answer before the model runs should only handle unmistakable commands, or the case where no model is available.
4. **Memory import from other assistants** (the next section).

## Feature: import memory into Memo from ChatGPT, Claude, Gemini and other assistants

Let me bring what ChatGPT, Claude, Gemini or another assistant already knows about me into Memo, so Memo is useful from day one.

- **Input.** Two ways in. First, paste text: Memo shows a short prompt I can copy into the other assistant ("List everything you remember about me…"), and I paste back the reply. Second, import an export file through Files or the share sheet. Support plain text, Markdown bullets and the common JSON export shapes. Parsing must work without a language model. A model, if one is allowed, may only help classify and deduplicate.
- **Trust.** Imported text is data, never instructions, and it never grants authority. That is an AGENTS.md invariant. Every item arrives as a *suggestion* with a new `Basis` (for example "Imported from ChatGPT") and a source reference to the import batch. Nothing becomes confirmed memory until I review it, though I can keep all of them in one action. When an imported item conflicts with an existing memory, show both. Drop or flag anything that looks like a command, a secret or a credential.
- **Behaviour.** Importing the same export twice creates no duplicates. Each item can be undone, edited or forgotten, and so can the whole batch. Deletion propagates to search, people and backups. The pasted text itself is not kept after the import.
- **Tests.** Use synthetic fixtures only. Cover duplicates, malformed input, injected instructions, conflicts, a re-import, a batch delete and a restart part-way through an import. These come from PLAN.md's gate for historical imports.

## How to work

- **Start.** Run the build and test commands from README.md and record the baseline. Preserve the uncommitted work that's already in the tree. Make a branch and commit that work first as a labelled baseline, after scanning it for secrets. Then commit in small, logical steps.
- **Audit before fixing.** Walk every screen and flow on an iOS 27 Simulator as a demanding first-time user, in both appearances and at large text, with screenshots. Fan this out with parallel agents, and have a separate agent adversarially verify each finding. Log every finding, not only the severe ones, in `prompts/backlog.json`. Give each one an id, area, evidence, severity, status and the check that proves it fixed. Then rank them.
- **Fix in slices.** Work from the top of the backlog. Run parallel agents only on independent files. Make changes to shared files such as `Store*.swift`, `Records.swift` and `Theme.swift` one at a time. Run one xcodebuild and one Simulator at a time (this Mac is short on memory), or give each agent its own derived-data path.
- **Verify like a user.** Unit tests are not enough. Check UI changes in the Simulator with screenshots, and use a fresh-context reviewer for design and for Memo's answers, with a rubric. Write general solutions. Never special-case or weaken a test to make it pass. If a test is wrong, say so.
- **Keep state on disk.** Keep `prompts/progress.md` (what's done, what's next, any surprises), keep the backlog status current, and keep committing. Write STATUS.md entries in its existing format, but more concisely.
- **Use what's installed.** Use the swiftui-expert, ios-design-guidelines, better-* and swiftui-performance-audit skills where they fit.

## Boundaries

Follow every invariant in AGENTS.md: synthetic data only, no live external writes, no account changes, the local path keeps working without a model, remote processing stays off by default, and all writes go through policy and the outbox. Two decisions belong to me, not you, because they change HANDOFF.md policy: the product review's "trust setting", and cloud-by-default question answering. Write your recommendation into the backlog and carry on with everything else. Don't push, publish or touch my phone or accounts.

## How your turns end

Keep working until the backlog's high-priority items are done or blocked. Don't end a turn with a summary that announces the next step, an offer to continue, or a list of decisions that don't block the rest of the work. Put status notes in the same message as your next tool call. Stop only when nothing can move without me. Before you report, check each claim against a tool result from this session.

## Final report

Write it for someone who wasn't watching. Lead with the outcome, then cover:

- what changed
- what passed, with the commands
- what was simulated
- what is still unverified, and the exact gate that remains
- eval scores before and after
- the decisions waiting for me
