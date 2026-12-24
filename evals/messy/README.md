# Messy-library scores

What Afterthought shows unprompted and what it answers, over invented recordings shaped like a real library (`Tests/Fixtures/messy`). 28 recordings are for tuning (`dev`). 15 are held out (`held`), written separately and scored as totals only. Five banks of short snippets and two long banks (`snips-a` to `snips-e`, `long-a`, `long-b`) were written later by writers who hadn't seen the rules. `asks` is 36 more questions about the `dev` recordings, written by someone who hadn't seen the search code.

```bash
xcrun swiftc -parse-as-library -D FIXTURES App/Core/*.swift Tests/MessyEval.swift -o "$work/MessyEval"
"$work/MessyEval" finds dev; "$work/MessyEval" evidence dev; "$work/MessyEval" plain dev; "$work/MessyEval" answer dev out.json
"$work/MessyEval" plain asks; "$work/MessyEval" ask dev "when is my food handler card due"
"$work/MessyEval" review-prompts dev "$work/review"; "$work/MessyEval" review dev "$work/review"
```

**How finds are scored.** The first screen is worked out an hour after every recording, and once more today. Everything that qualifies is compared with the labels. *Worth it* counts items that match a `clear` moment, on the right day, once. Items that match an `ok` moment count neither way. Noise, wrong days and duplicates are errors. The app shows at most one of these a day, so in use fewer appear than *clear moments shown* suggests.

**How answers are scored.** A word check, then a judge that reads for meaning. Apple's on-device model answers in the script (greedy). `review-prompts` and `prompts` write what an allowed cloud model would be sent; Claude Sonnet answered them as a stand-in. No account was called.

## Finds

| Run | Set | Worth it | Clear moments shown |
|---|---|---|---|
| Before this pass | dev | 4/25 (16%) | 4/25 (16%) |
| Before this pass | **held** | 2/14 (14%) | 2/14 (14%) |
| Rules only | dev | 20/20 | 20/25 (80%) |
| Rules only | **held** | 6/8 (75%) | 6/14 (43%) |
| Rules only, first unseen run | snips-d | 16/26 (62%) | 16/28 (57%) |
| Rules only, first unseen run | snips-e | 21/34 (62%) | 21/30 (70%) |
| Rules only, after fixing causes those showed | snips-d, snips-e | 21/27 (78%), 21/26 (81%) | 21/28, 21/30 |
| An allowed model picks | dev | 20/21 (95%) | 20/25 (80%) |
| An allowed model picks | **held** | 12/13 (92%) | 12/14 (86%) |
| An allowed model picks | snips-d, snips-e | 22/29 (76%), 24/31 (77%) | 22/28, 24/30 |

What this says: with rules alone the target (90% worth it, half of the clear moments) is **not met**. With an allowed model it is met on the held-out set, which holds only 14 clear moments, and not on the two snippet banks. The 95–100% scores on tuning sets say little about new recordings; the 62% first runs say more.

### The suggestions list (later on 23 December)

The app now shows a list instead of one a day. Without a model it leaves out dates someone only mentioned. An allowed model also words each suggestion and may add up to two ideas from a recording. Claude Sonnet stood in for it.

| Run | Set | Worth it | Clear moments shown |
|---|---|---|---|
| Rules only | dev | 11/11 | 11/25 (44%) |
| Rules only | **held** | 3/4 (75%) | 3/14 (21%) |
| Rules only | snips-d, snips-e | 20/24 (83%), 15/17 (88%) | 20/28, 15/30 |
| An allowed model picks, words and adds | **held** | 13/14 (93%) | 13/14 (93%) |
| An allowed model picks, words and adds | snips-d | 25/34 (74%) | 25/28 (89%) |

The held-out set is small, and the snippets are deliberately hard. Of the nine misses in `snips-d`, four are wrong days. The wording itself, and the titles and summaries, were not scored.

### Insights (evening of 23 December)

The model now reads whole recordings and weighs its notes with context (`read-prompts`, `weigh-prompts`, `insights`). Fixtures use their true days here. Claude Sonnet stood in for the model and, separately, judged. `life` is a new bank about family life.

| Set | Told | Clear moments shown | Judge: accurate | Judge: worth it |
|---|---|---|---|---|
| dev | 7 | 7/25 | 7/7 | 7/7 |
| life | 6 | 6/8 | 6/6 | 6/6 |
| **held**, first run | 6 | 6/14 | 6/6 | 6/6 |
| **held**, second run | 5 | 4/14 | 3/5 | 4/5 |
| **held**, final | 4 | 4/14 | 3/4 | 4/4 |
| life, rules only | 4 | 3/8 | | 3/4 |

One error in the second run joined two plans on the same weekday in different weeks, so both prompts now ask for actual dates. That came from the judge's category, not from reading the set, but the final run is no longer a first look. The prompts for dev and life changed by the same line after their runs. The last error is an ambiguous day.

What this says: what it tells is mostly right, but these are 17 items, and it shows fewer than half of the clear moments. That is lower than the list it replaces (13/14), on purpose: the owner asked for far fewer.

## Answers

Correct, or honestly says it couldn't find it when the answer isn't there. Judged for meaning by Claude Sonnet.

| Run | dev (32) | asks (36, unseen) | **held (20)** | Invented |
|---|---|---|---|---|
| Before, no model (word check) | 6 | – | 5 (25%) | – |
| Before, on-device model | – | – | 10 (50%) | – |
| Now, an allowed cloud model (stand-in) | 28 (88%) | 34 (94%) | 20 (100%) | 3 in dev, 0 in asks, 0 in held |
| Now, on the iPhone alone: shows the moments heard | 17 (53%) | 24 (67%) | 11 (55%) | 0 |

The target (85%) is met with a cloud model and **not** met on the iPhone alone. There, the moments shown are real words from real recordings, but in a third to nearly half of questions they aren't the right ones, or the app doesn't say plainly that the answer isn't there. That is why it opens with "It may not be the answer."

The three inventions in dev were two "we" lines credited to the owner and one "never said" that was too strong. The prompt and `Grounding.credited` changed afterwards; dev was not judged again. The cloud totals, and dev on the iPhone alone, were judged before the last ranking and card changes. The right passage still reaches the model for 17 of 17 held-out questions and 29 of 30 in `asks`.

## Known faults in the fixtures

Labels were not changed.

- `snips-d` has three lines whose day is ten or more days away but is spoken as a bare weekday. Nobody could tell which week was meant. They count as wrong days.
- `snips-e` has lines (`se10`, `se45`, `se46`) where what was shown is arguably right but the label sits on another line. They count as noise.
