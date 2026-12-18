# Transcription engine check · 13 December 2026

**Original decision on 13 December:** keep Apple SpeechAnalyzer as the only engine. See the [updated implementation and model comparison](2026-12-16-technical-transcription-and-context.md) for the opt-in Parakeet engines. It is free, local, maintained by iOS and needs no app download. Parakeet was more accurate on clean synthetic speech, but published comparisons on real recordings disagree, and a second runtime adds a large download and maintenance work. Revisit only with the real-recording test below.

## What was measured

Mac (Apple silicon, macOS 27.2.1, Xcode 27.1). The audio was a synthetic 254.5-second, three-voice conversation made with macOS system voices (`say`). The script has four topics, a split spoken request, sarcasm, a hypothetical, reported speech and "used to". There was a clean version and one with added noise (0.08 amplitude). No real person's voice was used.

| Engine | Clean WER | Noisy WER | Time for 254 s |
| --- | --- | --- | --- |
| Apple SpeechTranscriber (in-app path, 5-minute slices) | 0.023 | 0.047 | 1.7–2.1 s |
| FluidAudio Parakeet TDT v2 (0.18.7) | 0.003 | 0.013 | 0.6–0.9 s after a 31 s first load and download |

Typical Apple error: "apply early action" became "reply reaction". Names and app terms were fine.

## Why synthetic numbers are not the answer

TTS voices are clean, evenly paced and have no overlap, distance or wind. A NotePin worn on clothing hears the wearer close and others far away. Published comparisons on real audio point in different directions:

- [9to5Mac](https://9to5mac.com/2025/07/03/how-accurate-is-apples-new-transcription-ai-we-tested-it-against-whisper-and-parakeet/), podcast: Apple about 10.3% WER, Parakeet about 12.3%.
- [Argmax](https://www.argmaxinc.com/blog/apple-and-argmax): Apple 14.0 against whisper-small 12.8 on their set.
- [Gigazine on Inscribe's benchmark](https://www.gigazine.net/gsc_news/en/20260714-apple-speech-analyzer-benchmark/): Apple ahead of Whisper Small.
- [heise](https://heise.de/-10475273): Apple much faster than Whisper.
- [FluidAudio Parakeet v3 model card](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) and [Towards AI](https://pub.towardsai.net/parakeet-vs-whisper-for-local-dictation-speed-accuracy-and-vocabulary-in-2026-f809fcc4271c): Parakeet strong on English dictation.

WhisperKit was not run. It is the slowest of the three on device, and the published numbers above do not show an accuracy lead large enough to justify its model size.

## What changed in the app

- The recognizer receives the request phrase and the names the owner has confirmed as contextual vocabulary (`AnalysisContext.contextualStrings`). Names are never inserted into a transcript by themselves.
- Lines keep the recognizer's end time, so conversation boundaries and seeking use real pauses.
- Abbreviations such as "Mr." no longer end a sentence or a request title.
- Settings → Transcription shows the engine, language, where it runs, model status and the vocabulary count, with short explanations.

## Gate to revisit

With the owner's consent, transcribe the same 10 real NotePin recordings with both engines, totalling at least 60 minutes and including two-person and noisy cases. Hand-correct a reference for 10 minutes. Switch only if Parakeet is at least 3 WER points better on the wearer's own speech and not worse on other speakers. Check its first-run download, its memory use on the target iPhone and its thermal behaviour over an hour of audio. The scratch harness lives outside the repository. A lower-cost model can rebuild it from this description.

## Speaker separation on the same audio

FluidAudio 0.18.7 diarization ran in 0.9–2.5 s. It separated the female voice cleanly (15 of 16 lines). It merged the two male system voices into one label, and changing the clustering threshold from 0.5 to 0.7 made no difference. The app therefore prefers an anonymous label to a guess, lets the owner name a label for one recording and correct any single line ("Who said this?"), and never treats a voice match as authority.

## 16 December 2026 · Local recognizer pilot

Parakeet TDT v2 is the first candidate for an optional on-device pilot. Apple SpeechTranscriber stays the default until the phone and longer recordings are tested. Keep decoding, speaker attribution and memory extraction separately measurable.

- Public reference check. Nine excerpts from the AMI test split of the [Open ASR Leaderboard dataset](https://huggingface.co/datasets/hf-audio/open-asr-leaderboard), at row offsets 45–47, 528–530 and 913–915. All engines received the same 16 kHz mono audio. On 86.9 seconds and 223 reference words, corpus word edit rates after lowercasing and stripping punctuation were 8.5% Parakeet TDT v2 (19 edits), 16.1% Apple SpeechTranscriber (36 edits) and 18.4% Whisper Large v3 Turbo Q5 (41 edits). This small, clustered sample is a selection signal. It does not estimate accuracy on all AMI meetings or on wearable audio.
- Original NotePin check. Whisper Large v3 Turbo Q5 processed all three previously matched 45-second excerpts locally on the Mac in 3.0–3.7 seconds each, including process startup and model loading. It reproduced three of the four previously surfaced fragments. Speaker identity and memory relevance still need their own checks. Pairwise disagreement on those clips is insufficient to adjudicate transcription accuracy. No private samples or transcripts were uploaded.
- Pilot design. Use supported Core ML components and a pinned model. Preserve timestamps, display which recognizer produced the transcript, and keep Apple available immediately. Allow reprocessing an existing recording locally while retaining the previous transcript and explicit corrections. Compare the same recordings on the target iPhone, including a long run with thermal, memory, battery and interruption observations. Use public labeled audio for accuracy regression and original NotePin excerpts for audibility and failure-mode coverage. Keep hosted transcription off by default.
- iPhone 15 Pro check, 17 December 2026. Build 6 ran both pinned Parakeet models and Apple Speech on two existing NotePin recordings, one minute each, starting at 1195 s and 1390 s. Audio and transcript text stayed on the phone. The report stored only timing, word counts, timestamped span counts, thermal state and word-edit distance against Parakeet English. Parakeet English produced 205 and 166 words in 0.74 s and 1.03 s. Apple produced 205 and 162 words in 1.49 s and 1.24 s, with 36 and 29 edits. Parakeet Multilingual produced 223 and 171 words in 0.48 s and 0.80 s, with 31 and 19 edits. Thermal state stayed nominal. First-time model setup took 191 s for English and 100 s for Multilingual. This is a short disagreement and speed check, not a reference-transcript accuracy score and not the long thermal or battery protocol.
