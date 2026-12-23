# Messy-library scores

What Afterthought shows unprompted and what it answers, over 43 invented recordings shaped like a real library (`Tests/Fixtures/messy`). 28 are for tuning (`dev`). 15 are held out (`held`), written separately and scored as totals only.

```bash
xcrun swiftc -parse-as-library -D FIXTURES App/Core/*.swift Tests/MessyEval.swift -o "$work/MessyEval"
"$work/MessyEval" finds dev; "$work/MessyEval" evidence dev; "$work/MessyEval" answer dev out.json
```

**How finds are scored.** The first screen is simulated an hour after every recording, and once more today. Everything it would show is compared with the labels. *Worth it* counts items that match a `clear` moment, on the right day, once. Items that match an `ok` moment count neither way. Noise, wrong days and duplicates are errors.

**How answers are scored.** A word check, then a judge that reads for meaning. Apple's on-device model answers in the script (greedy). The app's cloud models are not called.

## Runs

| Run | Set | Worth it | Clear moments shown | Evidence reached the model | Answers, on-device model | Answers, no model |
|---|---|---|---|---|---|---|
| Before this pass (23 Dec) | dev | 4/25 (16%) | 4/25 (16%) | 11/27 | see below | 6/32 |
| Before this pass (23 Dec) | held | 2/14 (14%) | 2/14 (14%) | 8/17 | see below | 5/20 |

## Label corrections

None so far.
