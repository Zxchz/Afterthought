# Smaller audio after transcription · 24 December 2026

**Decision.** Opus speech at a 12 kbps variable-rate setting, 60 ms packets, in CAF, with the encoder built into iOS (`AVAudioConverter`). No new dependency.

NotePin audio arrives as Opus at 32 kbps, 14.4 MB an hour. It is already compressed, so the gain is about three times, not the ten or more possible from uncompressed audio.

## Transcription accuracy

One synthetic two-minute script (computer voice) passed through 32 kbps Opus first, as NotePin audio is, then through each setting. Real Nano, iOS 27.3 Simulator. "Far" adds echo, a second voice, muffling and low volume.

| Setting | MB an hour | Clear | Noisy | Far |
| --- | --- | --- | --- | --- |
| Before | 14.4 | 0.5% | 2.2% | 6.1% |
| 16 kbps | 7.2–7.5 | 0.5% | 2.9% | 6.8% |
| **12 kbps** | **4.8–5.4** | **0.7%** | **2.7%** | **6.6%** |
| 8 kbps | 3.1–3.7 | 0.5% | 6.3% | 12.9% |

8 kbps drops to telephone bandwidth, which doubles mistakes in poor audio. 16 kbps costs more space for no measured gain. Differences under one point are within noise for one script.

## Other checks

- **Voices.** Six computer voices, the app's speaker model: same person at least 0.87 after (0.89 before), different people at most 0.62 (0.63 before).
- **Two hours, partly quiet.** 3.3 MB an hour, 61 seconds on this Mac, 11 MB of memory, constant 10 ms offset where sound was present.
- **Rejected.** AAC and HE-AAC at 12 kbps were larger (6 MB an hour). `AVAudioFile` ignores low Opus rates (10 MB an hour at best). The xHE-AAC encoder didn't open with the settings tried.

## Limits

Computer voices say little about real rooms. Each recording loses a little quality once; the app never compresses a copy twice. Not measured on an iPhone: speed, heat and battery.
