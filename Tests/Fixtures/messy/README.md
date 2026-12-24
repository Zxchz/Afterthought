# The messy library

A synthetic library shaped like a real one: a wearable recorder worn all day, automatic speech recognition, almost nothing labelled. Every person, place and event is invented. It measures two things: whether what Afterthought shows unprompted deserves a few seconds, and whether its answers are right.

- `dev/` is for diagnosis and tuning.
- `snips-*/` and `long-*/` are extra banks in the same format. Each was scored once before anyone tuned against it; those first scores are in `evals/messy/README.md`.
- `life/` is a later bank about family life, for insights that need context from more than one recording.
- `held/` is held out. It was written separately. **Score it, never read it and never tune against it.** Report aggregate numbers only.

Never change labels to reach a score. If a label is wrong, record the correction and the reason in `evals/messy/README.md`.

## The owner

Jordan, a college student with a part-time job, wears the recorder. Jordan has friends, family, classes and errands. The recorder hears lectures, group hangouts, car rides, meals, work shifts, TV and videos, phone calls (one side), and Jordan talking to themself.

## Recordings: `*.txt`

Any number of recordings per file. `#` starts one:

```
# key: lot | title: Recording | day: -6 | time: 14:20 | dated: no | kind: group
@topic 0:00-6:10 Conversation at 0:00
@topic 6:10-14:00 Parking permits | Someone explained how the permit lottery works.
[0:03] ?: okay so where did you end up parking
[0:07] Speaker 2: the the far lot by the gym it's like a ten minute walk
[0:15] You: I'll bring you the spare permit on Friday
[0:19~] ?: and the going to the of it was
```

- `day`: days before today (0 is today). `time`: when it started. `dated: no` means the recorder didn't report a time, so the app only knows when it was imported.
- `title`: what the app has today. At least half are just `Recording`.
- `kind`: `lecture`, `group`, `one-on-one`, `media`, `errand`, `call`, `work`, `note`. For the reader and for reports. The app never sees it.
- `@topic start-end title | summary`: optional conversations inside the recording, with weak machine titles. The summary is optional.
- Lines: `[m:ss]` or `[h:mm:ss]`, a speaker, then the words. `?` is unlabelled. `Speaker N` is a voice nobody named. A name is a voice the owner named. `You` is the owner. `~` after the time marks words the recognizer was unsure of.

## Labels: `labels.json`

```json
{
  "moments": [
    {"at": "lot@0:15", "also": ["lot@0:11"], "value": "clear", "kind": "promised", "day": -4, "who": "You",
     "what": "You said you'd bring someone the spare parking permit on Friday."}
  ],
  "questions": [
    {"id": "d01", "q": "How does the parking permit lottery work?", "type": "lookup",
     "evidence": ["lot@7:02", "lot@7:20"], "expect": [["seniority", "seniors first"], ["august"]],
     "forbid": ["first come"], "absent": false, "answer": "Seniors draw first, in August."}
  ]
}
```

**Moments** are judged as of the day they were recorded: would the owner be glad an app they open twice a week pointed this out in the next few days?

- `clear`: yes, obviously. It still mattered after the conversation ended, it concerned the owner, and it is easy to forget.
- `ok`: true and harmless, but marginal. Not counted for or against.
- Anything not listed is not worth surfacing. Showing it is an error.
- `kind`: `date`, `asked`, `promised`, `reminder` or `other`. `day`: the day it happens, relative to today, or null when it has none or can't be known. `who`: who said it, as labelled, or null.

**Questions** are what the owner would really type. `expect` is a list of groups, and a correct answer contains at least one alternative from every group (case-insensitive). `forbid` must not appear. `absent: true` means the library doesn't hold the answer, so the right reply is that it couldn't be found. `type`: `lookup`, `person`, `period`, `asks`, `advice` or `absent`. `answer` is a reference for a human or model judge.

**Weekdays.** Tests run on any day, so a line never names a fixed weekday that has to be true. `{+3}` in a line is the weekday three days after that recording. `{lot+3}` in a question, an answer or a moment's `what` is the weekday three days after recording `lot`. The loader (`App/Core/MessyLibrary.swift`) fills them in. Keep the number under 7: a bare weekday can’t mean a later week.
