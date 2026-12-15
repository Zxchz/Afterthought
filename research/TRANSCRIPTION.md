# Transcription engine check · 13 December 2026

**Decision: keep Apple SpeechAnalyzer as the only engine.** It is free, local, maintained by iOS and needs no app download. Parakeet was more accurate on clean synthetic speech, but published comparisons on real recordings disagree, and a second runtime adds a large download and maintenance work. Revisit only with the real-recording test below.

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
