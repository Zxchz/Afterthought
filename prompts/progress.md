# Production pass · progress

Brief: prompts/production-pass.md. Branch: production-pass. Re-read both after compaction.

## Done (18 Dec)
- Baseline e4ac759: Debug build clean, 20 README suites pass.
- Synthetic library fixture + Debug-only loader (AFTERTHOUGHT_FIXTURE_LIBRARY).
- Audit: Simulator walk (SIM-10..60, 55 screenshots in Screenshots/audit, gitignored), code audits (DESIGN, MEMO, PROD, A11Y), two adversarial verifiers (verdicts-a/b). Merged and ranked in prompts/backlog.json (149 items).
- USER-01 / USER-02: Clarity filter (App/Core/Clarity.swift), PeopleIndex name filter. ClarityTests 33 checks.
- Brief date fixes SIM-02..05 with BriefTests cases. Home verified in Simulator (Screenshots/fixed/home-light.png).
- Memo: retrieval/routing moved to Core, new grounded prompt, citation normalisation. Eval: baseline 29/36 all checks → 33–34/36 (evals/memo/baseline.json, after-3.json, after-4.json).
- Memory import (App/Core/MemoryImport.swift, Store+Import, MemoryImportView): paste or file, holds instructions/secrets, conflicts, idempotent re-import, batch keep/remove. MemoryImportTests 52 checks. Simulator verified (Screenshots/fixed/import-*.png). Schema 4.
- MEMO-01, MEMO-09, MEMO-16 fixed (83fcf46).

## Surprises
- Apple on-device model runs on this Mac, so the eval scores real answers.
- Prompt examples leaked into answers (names and the dentist example matched fixture items); examples now use names absent from the fixture.
- Return in a vertical TextField ends editing: multi-line paste box uses TextEditor.
- SIM-11 reproduced live: transcript line intercepts taps on Back.

## Next
- Open highs: DESIGN-01..05, MEMO-04, MEMO-05, PROD-04, SIM-10, SIM-11, SIM-18, SIM-23, SIM-29, SIM-35, SIM-40, SIM-44, SIM-52, SIM-53.
- Then mediums, a Simulator recheck of fixed-pending-check items, STATUS.md, final report.

## 18 Dec, late
- Done: AX5 Home dates as text, drawer labels whole (SIM-52/53); search under the title on all screens (DR-10); import review polish; Stop imports confirms; Memo background-audio note + unknown-name hint + profile facts only for first-person questions (eval after-8 35/36); SIM-23 ignore recording; SIM-10 keep edited titles + Undo. All 23 suites pass; Debug and Release builds succeed.
- Fresh reviews: evals/memo/review.json (167 → 229 of 330), prompts/audit/design-review.json (DR-* items in backlog).
- Next: medium items (A11Y-08 small buttons, DR-11/12 Memory row affordances, MEMO-02, attribution "you told me" for others' words), SIM-61.
- No high-priority item is open except DEC-01/DEC-02 (owner decisions).
