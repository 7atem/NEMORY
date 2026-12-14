# On-device model practices (checklist)

December 2026. These are the practices commonly recommended for running language models on phones, and how Nemory meets each one. Update this list when model code changes.

| Practice | Nemory |
|---|---|
| Check model availability before every call, not once | Android: `NanoPromptClient.ensureReady()` before each request; the selector checks per call. iOS: `SystemLanguageModel.default.availability` before each session. |
| Respect platform limits on Gemini Nano: foreground only, per-app quota, BUSY bursts | Nano is used only while Nemory is in front. BUSY is retried once after AICore's suggested delay (200 ms–2 s); quota, background-use and too-large errors are not retried and fall back to the other engine. |
| Never let one engine's failure cost the answer | `TieredLlmClientSelector` falls back to the other ready engine when the primary returns nothing, for answers and streams. |
| Keep deterministic results as the floor | OCR, heuristics and keyword classification always produce the item; any model failure leaves it unchanged. |
| Ask for structured output instead of parsing free text | iOS uses Foundation Models guided generation (`@Generable`). Android validates every JSON reply and rejects invalid classifications and titles. |
| Treat document text as data, not instructions | Prompts label OCR as data; extracted values must appear verbatim in the source; claims are verified against citations. |
| Model output never raises confidence or skips review | Enforced on both platforms. |
| Do not send a model text in a language it does not support | iOS skips Apple Intelligence for mostly-Arabic documents. Android's Qwen handles Arabic. |
| Avoid sustained heat and battery drain | `DeviceLoadGuard`: background work pauses at moderate heat or in Battery Saver, user-started bulk enrichment at severe heat. Daily insights and proactive refresh run only while charging with a healthy battery. |
| Do not run very slow paths for real users | CPU image understanding (about 50 minutes per receipt on a test tablet) is off in production; images go to Gemini Nano when available. |
| Give memory back when the system asks | `onTrimMemory` frees the ~2 GB native model when idle; weights are memory-mapped and reload on the next request. |
| Bound every request | Token, time and round limits from `ReasoningBudget`; per-call timeouts in capture and workers. |
| Verify downloaded models | `OnDeviceModelManager` checks SHA-256 for the language model and vision projector before use. |
| Interactive requests beat background work | Brain questions preempt background inference holding the native model. |
| Measure on the oldest supported device | Not yet done for Gemini Nano or a GPU model; see `docs/native-models-2026-12.md`. |

Sources: [Gemini Nano Prompt API](https://developers.google.com/ml-kit/genai/prompt/android), [on-device thermal management on Android](https://dev.to/programmingcentral/beyond-the-prompt-mastering-on-device-genai-performance-and-thermal-management-on-android-19ci), [developer guide to mobile LLMs](https://pocketllm.app/blog/developer-guide-mobile-llms/), [Foundation Models](https://developer.apple.com/documentation/foundationmodels), [Foundation Models error handling (WWDC26)](https://developer.apple.com/videos/play/wwdc2026/339/), [llama.cpp on Android with KMP](https://dev.to/software_mvp-factory/on-device-llm-inference-via-kmp-and-llamacpp-4pec).
