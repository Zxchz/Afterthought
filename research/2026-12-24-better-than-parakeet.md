# A better transcription model than Parakeet?

24 December 2026. Web research only: nothing was downloaded, run or changed in the app. The app uses Parakeet TDT 0.6B v2 through FluidAudio 0.18.7. The target phone is an iPhone 15 Pro.

**Update, same day:** the owner chose Nano and it is now in the app. Results are at the top of `STATUS.md`.

## Finding

**Cohere Transcribe 2 Nano** (7 December 2026, 450M parameters, Apache 2.0) is the best candidate. It is more accurate than Parakeet in most noisy and far-field tests, about the same size, and runs on the Neural Engine through the library the app already has. It takes longer. Nobody has published battery figures for either.

## Accuracy

Word error rate, lower is better.

| Test | Parakeet | Nano | Who measured |
|---|---|---|---|
| Simulated far-field rooms (FFASR) | v2 17.52, v3 18.26 | 12.95 | [Leaderboard hosts](https://www.benchmarkalmanac.com/benchmarks/ffasr-leaderboard/) |
| CHiME-6, home conversations, distant mics | v3 16.37 | 14.92 | [Cohere](https://cohere.com/blog/transcribe-2) |
| AMI meetings | v3 9.01, Ultra 8.42 | 7.70 | [Cohere, leaderboard data](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) |
| Expo hall, one accented speaker, 6 min scored | v3 20.8 | 15.5 | [LeagueLabs](https://huggingface.co/blog/LeagueLabs/stress-testing-cohere-transcribe-2-neurips) |
| English, noise as loud as speech | Ultra 8.75 | 7.03 | [Whisper Notes](https://whispernotes.app/blog/cohere-transcribe-2-nano-vs-parakeet-whisper) |
| English podcasts | Ultra 15.57 | 14.76 | Whisper Notes |
| 25 min of English | v3 9.21 | 9.27 | Kingy AI, quoted by Whisper Notes |

Only the first row compares v2 directly. FFASR's rooms are simulated, and its paper reports a 41.3% average error at the lowest signal-to-noise ratio across contemporary systems ([paper](https://arxiv.org/html/2609.38897)). No model rescues very faint speech.

## Cost on a phone

| | Parakeet | Nano |
|---|---|---|
| Disk | v2 about 451 MB; Ultra about 630 MB | about 530 MB |
| 1 h of audio, iPhone 12 mini | Ultra 34 s | 98.5 s |
| iPhone 15 Pro | v2: 1 min in 0.74–1.03 s (our test, two clips) | [37× real time](https://huggingface.co/PageEcho/cohere-transcribe-2.0-nano-coreml), so about 97 s per hour |
| Memory, iPhone 15 Pro | not measured | 538–561 MB loaded |
| Heat, iPhone 15 Pro | nominal on two 1 min clips | nominal after 66 min of audio; "fair" after running it twice |

So Nano works roughly two to three times as long. **Battery is an estimate, not a measurement:** at an assumed 5 W for 97 s it is about 0.13 Wh, near 1% of an iPhone 15 Pro battery per hour of audio.

## Known problems

- Released 17 days ago. FluidAudio marks its Cohere support Beta. A [memory leak](https://github.com/FluidInference/FluidAudio/issues/1245) and [garbage output on one Mac](https://github.com/FluidInference/FluidAudio/issues/1242) were fixed in 0.18.7.
- Dense speech can fill a 35 s window and lose the end. Cut at pauses, about 20 s, and check `cappedWindows` ([guide](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/ASR/Cohere.md)).
- It sometimes repeats itself on songs. Music marking is still needed.
- Reports conflict on whether the Neural Engine works in the background. Test it.
- No custom word list.

## Others considered

| Model | Verdict |
|---|---|
| Parakeet Ultra | Fallback. Same speed as v3 and more accurate than v3; no direct v2 comparison found. One version setting plus a download. |
| Phonon-2, Parakeet Redux | Smaller or faster, not more accurate. Phonon-2 scores 21.06 far-field. |
| Cohere Transcribe 2 (2B) | Best in noise (8.13 far-field), but 2.3 GB and too slow on the phone tested. |
| TheWhisper large-v3-turbo | Close on benchmarks (AMI 7.01), but 14.32 far-field, a second library, and an SDK that needs a token. |
| Qwen3-ASR 1.7B | 13.41 far-field; about 4 GB of memory and 4× slower than Nano on a Mac. |
| TranscribePsy2 0.6B | Vendor says it beats Parakeet v3. No far-field score found. Watch. |
| Rumble-2-Flash | 16.2 far-field; needs a second runtime. |
| Apple Speech | English error 8.80 against 5.05 for Nano in Whisper Notes' test. Keep as the no-download default. |

## What would settle it

Run v2, Ultra and Nano on the same public noisy meetings, then on consented NotePin clips with a hand-corrected minute each. On the phone, compare battery, heat and background work over an hour of audio. Adopt Nano only if it makes clearly fewer errors on NotePin audio.
