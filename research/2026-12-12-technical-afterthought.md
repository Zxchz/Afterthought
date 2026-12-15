---
topic: Afterthought and Memo
type: Technical feasibility
date: 2026-12-12
goals: Dependable personal capture, evidence-backed memory and verified tasks without mandatory AI spend or developer hosting
methodology: Official documentation, repository and CLI package inspection, published benchmarks and disposable Mac probes
---

# Can Memo reliably turn speech into a task?

**Build around verified tasks. The original NotePin cannot be counted on for urgent delivery.** Use the wearable for retrospective capture. Give time-sensitive requests a direct, authenticated iPhone route through Siri or Shortcuts and chat. Both routes should lead to the same visible task history.

Assume English first, iOS 26+, the original NotePin and an optional computer. The seven linked studies below contain the evidence and test procedures. Confidence is medium for documented interfaces and low for performance estimates, subscription eligibility and compatibility with this phone. No personal account, wearable, signing profile or iPhone was tested.

## Key findings

**1. Transfer is the first bottleneck.** [Plaud](https://support.plaud.ai/hc/en-us/articles/50841410865049-Transfer-Files) documents automatic transfer on connection. Its [charging sync](https://support.plaud.ai/hc/en-us/articles/11681029415439-How-to-enable-Sync-to-cloud-while-charging-transfer) offers unattended upload when idle on configured Wi-Fi. Neither establishes access during recording or reliable locked reconnection while worn. Delay could extend until docking. [Apple](https://developer.apple.com/forums/thread/685525) also rules out guaranteed periodic app execution. See [NotePin paths and field trials](2026-12-12-technical-afterthought/plaud.md).

**2. Speech and intent classification failed independently.** In [local experiments](2026-12-12-technical-afterthought/experiments.md), Apple transcription rendered a synthetic “add it to TickTick” as “added to Tick Tick.” Separately, a structured classifier marked a quotation and an instruction to manipulate the classifier as explicit requests. Use these as regression cases. Field error rates remain unknown. Flag suspicious near misses for review. Start with recording review. The [revised handoff](../HANDOFF.md) gates an optional preauthorized private-task mode.

**3. A successful write can leave the outcome uncertain.** [TickTick's manual](https://developer.ticktick.com/docs/openapi.md) allows creation without a returned task ID. A lost reply creates similar ambiguity. The simulated queue avoided duplicate writes and false confirmations in 45 combinations by leaving uncertain actions unresolved. Verify against the actual task, including destination and deadline. See [connector and authentication trade-offs](2026-12-12-technical-afterthought/connections.md).

**4. Local processing is a credible baseline.** [Apple Speech](https://developer.apple.com/videos/play/wwdc2025/277/) supports long-form on-device transcription. A [single iPhone trial](https://framememo.aimakemore.com/engineering/on-device-transcription-benchmark/) favored FluidAudio Parakeet Ultra over WhisperKit Turbo on short meeting clips. It omitted Apple and both engines heated up under repetition. The [speech comparison](2026-12-12-technical-afterthought/speech.md) explains how to test real recordings and separate speaker labeling from authentication.

**5. Memory needs evidence across time.** [LongMemEval](https://arxiv.org/html/2410.10813v1) tests corrections, temporal reasoning and abstention. Our retrieval probe found relevant statements that could still support a wrong inference. Someone who stopped drinking coffee may still like it. Use the [memory contract](2026-12-12-technical-afterthought/memory.md) to keep claims reviewable and expire outdated answers.

## Technology choices and implementation priorities

| Rank | First choice | Alternative and decision rule |
|---|---|---|
| 1 | Import a finished MP3 or WAV, transcribe locally, approve and verify one private TickTick task | Keep local drafts visible if the account lacks personal token access. Never mark them delivered. |
| 2 | Add authenticated [App Intents](https://developer.apple.com/documentation/appintents) and chat for urgent capture | Test lock and unlock requirements. Keep the phone as sole executor even if an optional computer processes audio. |
| 3 | Combine literal transcript search with confirmed, dated memories and bounded retrieval | Add embeddings after testing names, contradictions and speaker changes. Keep source offsets independent of the model. |
| 4 | Use direct connectors for verified writes | Add scoped MCP reads and optional personal workflows when the core survives failures. |

Keep remote spend at zero by default. [OpenAI's quickstart](https://developers.openai.com/siwc/quickstart) offers eligible open-source clients a subscription path. Verify the actual grant and callback. Claude and Gemini have different restrictions. The [provider study](2026-12-12-technical-afterthought/providers.md) covers account terms, local alternatives and history migration.

## Risks and next steps

Check [iOS execution and signing](2026-12-12-technical-afterthought/ios.md) first. [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) expires in seven days. Feather requires separate valid authorization. Prove upgrades preserve protected data before trusting the installation.

Next test one real export and one authorized TickTick write with independent readback. Measure stop-to-file and file-to-verification separately. [Plaud's CLI guidance](https://support.plaud.ai/hc/en-us/articles/57751026815257-Plaud-CLI) and [agreement](https://www.plaud.ai/pages/user-agreement) leave permission for automated extraction and redistribution unclear. Resolve both before shipping polling. Keep manual import available throughout.
