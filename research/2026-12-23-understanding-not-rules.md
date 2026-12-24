# Understanding, not word rules

Why the app's suggestions felt hard-coded, what good assistants do, and what changed. No real names, quotes or transcript text appear here.

## What went wrong

1. **Word rules chose first.** Phrases like "make sure you" picked candidates. The model saw only those, with about seven lines either side, and could mostly just approve them.
2. **It knew nothing about the owner.** The same request can be noise or worth raising, depending on who asked and how much they mind.
3. **Old results stayed.** A review was redone only when the transcript changed, so poor results from an earlier version were still on screen.
4. **Long recordings were cut.** More than a third were too long, so only excerpts were read.
5. **Lyrics counted as speech.** Nothing told singing from talking.
6. **Splitting was eager.** Short pauses split a recording, up to 21 pieces in one.

## What the research says

- Give a model the right context and clear principles, neither brittle if-then rules nor vague advice: [Anthropic on context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents).
- Models offer help too often; staying quiet has to be a normal answer: [ProactiveBench](https://arxiv.org/pdf/2410.12361).
- Knowing the person improves when and how to help: [ContextAgent](https://arxiv.org/abs/2505.14668), [ProAgentBench](https://arxiv.org/html/2602.04482v1).
- Keep observations, and weigh them by recency, importance and relevance: [Generative Agents](https://arxiv.org/pdf/2304.03442).
- Cleaning audio before recognition can make transcripts worse: [2512.17562](https://arxiv.org/pdf/2512.17562), [2603.04710](https://arxiv.org/abs/2603.04710). So music is classified, not removed.
- Apple's [sound classifier](https://developer.apple.com/documentation/soundanalysis/snclassifysoundrequest) runs on the phone.

## What stays in code

Only what can be checked: the quoted line exists, no name was invented, dismissed things stay gone, at most three show. What matters is the model's judgment. Urgency is not a rule: late can still be useful.

## Limits

Lyrics under someone talking can still leak into a line. Recordings whose audio is gone can't be marked. A stand-in model was scored, not the owner's. Scores: `evals/messy/README.md`.
