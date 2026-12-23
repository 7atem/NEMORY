# On-device models: what Nemory uses and what to use next

December 2026. This is a research note, not a release decision. Every option below runs on the device, is free, and sends nothing to a cloud AI, as AGENTS.md requires. Claims from vendor pages are marked as such; nothing here has been measured on a Nemory test device yet.

## Status, 15 December 2026

- **Done: Arabic OCR on Android** (PR 21). PaddleOCR PP-OCRv5 detector and Arabic recognizer through ONNX Runtime, merged after ML Kit's Latin text. Reads a rendered Arabic bill exactly on the emulator in under a second; mixed Arabic/Latin lines are read reliably only for the Arabic part.
- **Done: multilingual search on both apps** (PRs 22 and this one). Instead of EmbeddingGemma (gated under the Gemma license, so it cannot be downloaded by the app without each user accepting terms), both apps use sentence-transformers' `static-similarity-mrl-multilingual-v1` (Apache-2.0): a lookup table, 11 MB, no ML runtime, under 1 ms per text. On our bilingual test set it ranks the right document first for 12 of 12 queries (All-MiniLM/USE: 7 of 12). The code is shared Kotlin (`shared/.../embeddings`), so Android and iOS embed text identically. EmbeddingGemma remains the upgrade path if its license becomes workable.
- **Done: runtime best practices on Android** (PR 20). Thermal and battery-saver pauses, memory release on `onTrimMemory`, fallback between Qwen and Gemini Nano, a single retry when Nano reports busy, CPU vision off in production.
- **Done: guided generation on iOS** (PR 19).
- **Not done, needs real devices:** making Gemini Nano the first choice and benchmarking Gemma 4 E2B on the GPU (recommendation 3), and `RecognizeDocumentsRequest` on iOS. Both depend on measurements on physical phones.

The rest of this note is the original research, kept for its reasoning and sources.

## What the apps used at the time of this note

| Job | Android | iOS |
|---|---|---|
| Text recognition (OCR) | ML Kit, Latin script only | Apple Vision `VNRecognizeTextRequest`, `ar-SA` then `en-US` (English first returns no Arabic) |
| Language model | Qwen3-VL-2B (GGUF, llama.cpp on the CPU, about 1.55 GB download); Gemini Nano text fallback; Gemma 3 1B download fallback | Apple Foundation Models (iOS 26, Apple Intelligence devices) |
| Image understanding | ML Kit labels and barcodes, TFLite classifier; CPU vision with Qwen3-VL is disabled because one receipt took about 50 minutes | Vision barcodes, OCR and image labels; from iOS 27, Foundation Models sees the image (needs an Xcode 27 build) |
| Search embeddings | All-MiniLM (English) and MobileCLIP, 100 dimensions, ObjectBox | None (keyword search) |

## The three gaps that matter most

1. **Arabic documents on Android are not read.** ML Kit's on-device text recognizer covers Latin, Chinese, Devanagari, Japanese and Korean scripts, not Arabic. The experimental Qwen-VL transcription is too slow on a CPU.
2. **Arabic search on Android is weak.** All-MiniLM is an English model, so Arabic titles and notes get poor semantic matches and fall back to keyword search.
3. **The Android language model is heavy.** A 1.55 GB download running on the CPU is slow and drains the battery. Phones that ship Gemini Nano already have a faster model on their NPU.

## Recommendations, in order

### 1. Arabic OCR on Android: PaddleOCR PP-OCRv5 Arabic (highest value)

- `arabic_PP-OCRv5_mobile_rec` is about 7.6 MB, Apache-2.0 licensed, and is reported at 81% accuracy on PaddleOCR's Arabic set, up from 74% for v3. It also reads English, Persian and Urdu.
- Another Android project already runs it as ONNX through ONNX Runtime (about 8 MB). Converting it to LiteRT should also be possible, but that is unverified.
- Run it only when `ArabicScriptCoverage` sees Arabic in the image, after ML Kit's pass, and keep the existing rule that extracted values must appear verbatim in the transcription.
- PaddleOCR may emit Arabic lines in visual (left-to-right) order, so the output needs a bidi reordering step and tests with real Arabic receipts and IDs.
- Size impact: about 8 MB recognizer plus a detector, compared with the 1.55 GB language model.

### 2. Multilingual search embeddings: EmbeddingGemma

- Google's EmbeddingGemma is an on-device embedding model trained on 100+ languages. Google says it runs in under 200 MB of RAM when quantized, and its output can be shortened from 768 down to 128 dimensions. LiteRT-LM ships it for Kotlin and Swift.
- Replacing All-MiniLM with it would give Arabic and mixed-language items real semantic matches on both platforms, from one model.
- It needs a new vector index (dimensions change). `EmbeddingBackfillWorker` already re-embeds older items, so the migration path exists.
- Measure Arabic retrieval quality on our own items before switching; Google's benchmark claims are not Arabic-specific.
- License: Gemma terms of use (free, with use restrictions); confirm they suit the store listing.

### 3. Android language model: prefer Gemini Nano, then a GPU model, before the CPU GGUF

- **Gemini Nano through ML Kit's Prompt API** runs on the NPU of supported phones (Pixel 9 and 10, Galaxy S26 and others), needs no download, and also accepts images (up to 10 per request). Nemory already has `NanoPromptClient`; make it the first choice wherever AICore reports it available, for capture enrichment as well as Brain.
- ML Kit also has task APIs on Nano (summarization, proofreading, rewriting, image description). Image description could give photo items searchable alt text with no extra model.
- **For phones without Nano**, benchmark **Gemma 4 E2B on LiteRT-LM** (GPU, text + image + audio, about 2.6 GB) against Qwen3-VL-2B on llama.cpp. Community reports show around 30–50 tokens per second on recent GPUs. A GPU vision model may finally make on-device document understanding practical; the CPU path does not.
- NPU back ends are chip-specific and can crash on some drivers, so use the GPU with a CPU fallback as the default.
- Measure on the SM-T975 tablet and one mid-range phone before changing the default. Keep Qwen as the fallback until then.

### 4. iOS: use Apple's frameworks better (done in this change)

- **Guided generation.** Document refinement now asks Foundation Models for a typed value (`@Generable`) with the lens limited to the six allowed values, instead of parsing free-text JSON. The OCR text is labelled as data, not instructions.
- **No confidence boost.** The model no longer raises a document's confidence to 0.90; its suggestion goes through review like any other.
- **No Arabic refinement.** Apple Intelligence does not support Arabic (16 languages as of iOS 27). Documents that are mostly Arabic now keep the deterministic bilingual classification instead of being sent to a model that cannot read them.

### 5. iOS: next steps to evaluate

- **`RecognizeDocumentsRequest` (iOS 26)** returns document structure: paragraphs, tables, lists and detected data. It could read receipt line items and totals more reliably than line-by-line OCR. Check its `supportedRecognitionLanguages` at runtime for Arabic before relying on it.
- **Same embeddings as Android.** iOS has no semantic search yet; EmbeddingGemma through LiteRT-LM's Swift API would give both apps the same search quality.

## What I would not do

- Re-enable CPU vision with Qwen3-VL for real users.
- Add any cloud model or paid API.
- Switch defaults without measuring on real devices: speed, battery, and Arabic accuracy.

## Sources

- [PaddleOCR PP-OCRv5 multilingual models](https://github.com/PaddlePaddle/PaddleOCR/blob/main/docs/version3.x/algorithm/PP-OCRv5/PP-OCRv5_multi_languages.en.md)
- [PaddleOCR Arabic reading-order discussion](https://github.com/PaddlePaddle/PaddleOCR/discussions/14971)
- [Arabic PP-OCRv5 as ONNX on Android (Scan-id #41)](https://github.com/kinanmjeed88/Scan-id/pull/41)
- [ML Kit text recognition v2 languages](https://developers.google.com/ml-kit/vision/text-recognition/v2/languages)
- [Introducing EmbeddingGemma](https://developers.googleblog.com/en/introducing-embeddinggemma/)
- [LiteRT-LM embedding models](https://developers.google.com/edge/litert-lm/embedding_models)
- [ML Kit Prompt API (Gemini Nano)](https://developers.google.com/ml-kit/genai/prompt/android)
- [ML Kit GenAI APIs on Gemini Nano](https://android-developers.googleblog.com/2025/05/on-device-gen-ai-apis-ml-kit-gemini-nano.html)
- [Gemma 4 on LiteRT-LM (community report)](https://www.forasoft.com/blog/article/neural-networks-on-android-369)
- [Foundation Models documentation](https://developer.apple.com/documentation/foundationmodels)
- [Apple Intelligence language coverage](https://www.macobserver.com/news/apple-intelligence-english-only-features-16-languages/)
- [Reading documents with Vision (WWDC25 summary)](https://wwdc-quick-look.swiftgg.team/en/articles/wwdc2025-272/)
