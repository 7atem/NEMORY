# VaultBrain / Nemory — Architecture Guide

On-device personal vault for documents and life admin. Kotlin, Jetpack Compose, Hilt,
Room (SQLCipher-encrypted), WorkManager, ML Kit, ObjectBox (vector store), TFLite.
App id is `com.nemory.app`; the user-facing name is Nemory.

The detailed product, architecture, privacy, testing, and release reference is
`NEMORY_MASTER_DOCUMENTATION.md`. Keep this implementation guide and that master
document aligned with source changes.

> **Nemory Intelligence V1 architecture is complete. V1.1 is the Quality, Performance, Validation and Release-Hardening milestone. Full CPU Qwen-VL vision is experimental and disabled for normal production use.**

Assessment & validation status (14 September 2026):
- Current Room schema is v20, extending the v19 `relationships` table (behavior-driving `RelationshipType` enum: `RENEWS`, `REPLACES`, `PAYMENT_FOR`, `BELONGS_TO`, `SAME_ENTITY`, `VERSION_OF`) with `evidence`, `confidence`, and `createdAt` columns. Relationship reads exclude archived/stealth endpoints and recheck decoy state after the query; writes go through `KnowledgeRepository.replaceRelationships` (decoy/archived/stealth/SKIPPED_PRIVACY guards, verbatim evidence, cap 24).
- Retrieval loop: `LocalAgent` in `core/ai/rag` performs read-only retrieval rounds bounded by `ReasoningBudget` (FAST/NORMAL/DEEP: 1/2/5 rounds, 15/45/90 seconds), with at most two queries per round and a 30-item candidate cap.
- Benchmark: 100-case deterministic JVM `IntelligenceBenchmarkTest.kt` passes 100/100 across retrieval recall, arithmetic, grounding, anti-hallucination, and cross-document reasoning. `ComplicatedScenariosBenchmarkTest.kt` adds 43 realistic messy-scenario contracts (cross-document sums, expiry/renewal windows, trap/anti-hallucination, lens-boundary classification, proactive ranking, bilingual retrieval, trip briefings, missing documents, recurring increases, media backlog) over a pinned clock; all 43 pass. The six issues it originally exposed are fixed in production: near-duplicate bills are suppressed and disclosed in sum facts, "renew in the next N days" parses to an expiry window (bilingual), expiring-soon excludes documents superseded via REPLACES/VERSION_OF/RENEWS relationships, and flight-invoice/visa/insurance-policy classification traps route correctly.
- Widget & alert privacy: `VaultBrainWidget` displays public launch shortcuts only (no unauthenticated previews on home screen); `WidgetUpdateWorker.clearLegacyState()` purges old Glance prefs; `AlertWorker` sets `NotificationCompat.VISIBILITY_PRIVATE` with generic titles/bodies to prevent lockscreen leakage, and uses atomic `claimVisible()` against duplicate delivery races.
- Claim Grounding & Verification: `ClaimVerifier` enforces verbatim citations across both `VaultItem` and `ExternalRecord` without length caps, failing closed to quoted excerpts. `RagEngine.queryStream` verifies evidence once after token generation finishes and retains `answer = result.text` during the verification status chunk to eliminate UI flicker and text wiping.
- Media Vault File-at-Rest Security: `MediaVaultStorage` stores files encrypted with AES-256-GCM at rest using hardware-backed keystore credentials, supports transparent streaming decryption via Coil's `VaultMediaFetcher`, and enforces complete fail-closed storage isolation in Decoy Mode (`DecoySessionState.isDecoy`).
- Vector Store Decoy Isolation: `VectorStore` checks `DecoySessionState.isDecoy`, returning empty results and suppressing mutations during decoy sessions.
- Vector Store Threat Model: `VaultEmbedding` rows live in the app-private ObjectBox vector store. They are protected by the Android sandbox and decoy-mode isolation but are not encrypted at rest with a separate key. Embeddings are derived from on-device OCR text and record summaries and are never sent to cloud AI. The privacy summary discloses this; do not treat the vector store as an encrypted vault.
- Interactive Mutex Preemption: `QwenLlmClient` implements `preemptBackground()` so foreground Brain chat queries immediately abort or preempt background analysis workers holding `nativeMutex`.
- Arabic Document Transparency: `ReviewScreen` shows a bilingual hint when little or no text was found in the document, asking for a title and keywords.
- Decoy mode Detail: `ItemDetailViewModel` observes `DecoySessionState.isDecoy` and immediately cancels load jobs and wipes `_uiState` upon decoy entry.
- Agent write confirmation: `PendingWriteCard` renders structured inline confirm/cancel cards for agent write proposals in Brain chat.
- Proactive intelligence: Today selects up to three insights with `DailyIntelligence` using proactive multi-factor scoring: `(0.30 * relevance) + (0.30 * confidence) + (0.25 * urgency) + (0.15 * novelty)`, requiring score > 70 and confidence > 0.6. The urgency dimension is blended with a code-computed prior over an injectable clock (`clock: () -> Long` constructor param, provided in `di/RagModule`): days-to-expiry decay (1.0 ≤7d, 0.7 ≤30d, 0.4 ≤90d, 0.2 later, 0.0 expired), missing-document signals (trips without hotels, vehicles without insurance via the tool registry, plus utility-bill recent-month gaps computed locally), and near-due SCHEDULED/SNOOZED reminders. Final urgency = `max(llmUrgency, codeUrgency * 0.7)` so a low LLM self-reported urgency cannot hide genuine time pressure.
- Release & Quality Gates: `:app:assembleRelease` passed with full native CMake compilation (`arm64-v8a` + `x86_64`) and R8 minification. `:app:lintDebug` reports 0 errors and 0 warnings. `check_localization.py` reports 100% bilingual parity.
- Cross-Platform Hardening & UI/UX Polish (December 2026): Completed 6 hardening/test waves across Android, KMP `shared`, and native iOS (`iosApp`), closing decoy/stealth/backup isolation gaps, fixing native llama.cpp UAF and `AtomicInteger` interactive preemption, eliminating main-thread IO and sync N+1 queries, adding light-mode lens contrast, full reduced-motion compliance, 48dp/44pt touch targets, RTL directional icon mirroring, iPad `.readableWidth()`, Accessibility5 stacked headers, and 15+ new JVM unit test suites. Both GitHub Actions workflows (`android.yml` and parallelized `ios.yml` with `ios-test` + `ios-ipa`) pass 100% on `main`.
- V1.2 Feature & Real-Device Parity (December 2026):
  - **Android Dynamic Brain Milestone 4**: `DailyInsightStore` enforces Decoy Mode guards and `filterDismissed(...)` on deterministic insights when the on-device LLM is unavailable; `DailyIntelligence` adds source-linked deterministic conflict & preparation proposals (passport/ID 6-month travel validity conflicts and same-day deadline/calendar schedule overlaps) alongside `ProactiveInsightWorker` (battery/charging constrained, revision-hashed, foreground-preemptable).
  - **iOS Real-Device Capture, Backup & Notifications**: Overhauled `PhotoLibraryScanner` (iCloud Photos network access, off-main-thread Vision OCR, Screenshots album priority, Arabic+English classification), fixed `LocationFetcher` / `CalendarConnector` / `ClipboardWatcher` / `DocumentIntelligenceService` / multi-page scan & HEIC import, decluttered `HomeView` and gated showcase Life Hub data on `@AppStorage("nemory_demo_mode")`, added passphrase-protected AES-256-GCM + PBKDF2-HMAC-SHA256 `.nemorybackup` export/restore (`VaultBackupManager`), sideload-safe `CFBundleDocumentTypes` + `nemory://` URL scheme (`.onOpenURL`), privacy-safe local `UNUserNotificationCenter` expiry/reminder alerts (`VaultNotificationScheduler`), and a `Pinned` filter in `VaultListView`.
  - **V1.3 Real-User Life Hubs & Full-App Audit Remediation (December 2026)**: Powered all 4 iOS Life Hubs (Finance, Travel, Health, Deliveries), Daily Briefing, and Siri App Intents directly from real Room vault items via single-query `IosVaultBridge.loadItemsWithDetails(lensTag:)` (eliminating N+1 loops and permanent listener leaks) while preserving Demo Mode as an opt-in target preview; added silent automatic Camera/Screenshot import on app open (`PhotoLibraryScanner.scanLatestPhotosSilently`) and unified Photos/Files/Camera classification onto `DocumentIntelligenceService.classifyTextOnly` (Arabic `ال`/proclitic normalization, Visa-before-Passport, whole-number currency amounts, non-airport route filtering); fixed Kotlin/Native iOS FTS search (`sanitizeFtsQuery` explicit Unicode ranges + OR fallback) and safe JSON metadata parsing in `VaultRepository`; hardened iOS Decoy Mode (`clearForDecoyMode()`, 17 guarded mutations, Face ID lock checks on Siri intents, hidden Medical Profile, first-launch `NSFileProtectionComplete`), rendered real CoreImage QR codes in `GatePassModalView`, upgraded `CaptureThumbnail` to ImageIO downsampling, removed unsolicited iOS pasteboard reads, restored opt-in Android PIN gate in `MainActivity.kt`, and wired Base64 image restore/export in `PortableNemoryBackupManager.kt`.
- Physical device testing: Verified on Samsung Galaxy Tab S7+ (SM-T975, Android 13). 13 database migration tests passed (including `Schema19MigrationTest`), backup/restore/rollback passed (`DriveBackupManagerInstrumentedTest`), and live tablet navigation, adaptive layout, and Decoy wipe verified.

## Module map

17 September 2026 follow-up: Today insight refresh is input-sensitive (one-second
coalescing, cancellation of stale analysis, model-ready retry, decoy clearing),
with bounded upcoming context and code-computed confidence/ranking gates.
`DYNAMIC_BRAIN_ROADMAP.md` records remaining planner placeholders, external-only
answer limitations, and the Gmail/tasks authorization and sync work still needed.

- `shared/` — Kotlin Multiplatform module hosting `LensId`, `KeywordDictionary`,
  shared Room database/bridge models, and the bilingual Compose Multiplatform sample.
  Both `iosArm64` (Release IPA) and `iosSimulatorArm64` (KMP + XCUITest) build and
  pass in macOS GitHub Actions (`ios.yml`).
- `app/` — application shell: `VaultBrainApplication` (Hilt + WorkManager config,
  keyword warmup), `MainActivity`, navigation (`navigation/VaultBrainNavGraph.kt`).
- `feature/vault` — home/Today screen (greeting, "Needs attention" prioritizer in
  `home/AttentionItem.kt`, ask composer), vault browser/search, item detail, review
  inbox, auth gate, onboarding, lens detail, personal collections
  (`CollectionsScreen.kt` list + detail, `CollectionsViewModel.kt`).
- `feature/capture` — capture pipeline (camera/gallery/share/voice/text), experience
  picker, review screen, `ShareActivity`, `ShareIngestionViewModel`,
  `DeferredItemAnalyzer`, `worker/DeferredAnalysisWorker`, `ExperienceDefinitions`,
  `PostSaveDuplicateDetector`, `MediaVaultStorage`.
- `feature/brain` — Brain chat (RAG Q&A over the vault, interactive `PendingWriteCard` for write confirmation).
- `feature/briefing` — daily briefing.
- `feature/voice` — on-device voice capture dialog.
- `feature/lens-money|lens-health|lens-travel|lens-bureaucracy|lens-media` — per-lens
  screens and lens-specific utilities (e.g. CSV export).
- `feature/settings` — settings.
- `core/common` — shared models (`VaultItem`, `ProcessingState`,
  `EnrichmentState`, `Classification`, `RelationshipType`), `ui/MetadataFields.kt`, user frequency tracking.
  `LensId` now lives in the KMP `shared` module and is re-exported via `api(project(":shared"))`.
- `core/database` — Room DB (encrypted, Schema 20), DAOs, `VaultRepository` (claim primitives for
  enrichment/indexing queues), external-context and Vault Reminder persistence.
- `core/integrations` — connector contracts, `PersonalContextEngine`, Android Calendar
  connector, Calendar sync and connection management.
- `core/vectorstore` — ObjectBox vector store (`VectorStore`, `VaultEmbedding`, app-private sandbox).
- `core/ai/vision` — `VisionAnalyzer` (colors/confidence-bearing labels/barcodes/classifier, parallelized,
  shared injected ML Kit clients), `DocumentClassifier` (TFLite, lazy interpreter behind a
  `TfliteRunner` seam provided in `di/VisionModule`), `di/VisionModule`. Pure label
  filtering/merge/color-bucketing logic and classifier argmax/buffer normalization live in
  companion-level helpers covered by JVM unit tests (`DocumentClassifierTest`,
  `VisionAnalyzerLogicTest`); `analyze()` and bitmap paths remain instrumented-only.
- `core/ai/heuristics` — `HeuristicExtractor`,
  `experience/ExperienceKeywordLibrary` (precompiled keyword regexes),
  `experience/parsers/*` per-experience parsers.
  `KeywordDictionary` now lives in the KMP `shared` module and is consumed via `implementation(project(":shared"))`.
- `core/ai/embeddings` — text/vision embedding models. Text uses `MultilingualStaticEmbeddingModel`
  (sentence-transformers `static-similarity-mrl-multilingual-v1`, Apache-2.0: a static WordPiece
  lookup table truncated to 100 dims, int8, 11 MB in `assets/embeddings`, pure Kotlin, so Arabic and
  English queries find documents in either language). Rebuilt by `tools/embedding-model/convert.py`
  (workflow `embedding-model.yml`, which also scores it against the old encoder). MobileCLIP stays disabled.
  The tokenizer, table and `SemanticSearch` ranker live in KMP `shared/.../embeddings` (only NFD
  decomposition is per platform), so iOS search uses the same model: the shared `VaultRepository`
  lists keyword (FTS) matches first, then items above `SemanticSearch.DEFAULT_MIN_SCORE` (0.35,
  calibrated in `SemanticSearchCalibrationTest`: no unrelated test document reaches it), and Brain's
  iOS fallback uses it before substring matching. iOS bundles the same two asset files via
  `iosApp/project.yml` and keeps vectors only in memory, cleared on Decoy Mode.
- `core/ai/rag` — `RagEngine` retrieval/rerank/answer pipeline (reads the vector store,
  validates numbered claim citations, and can add matching bounded external context).
- `core/ai/llm` — tiered on-device providers. `TieredLlmClientSelector` prefers the
  available Qwen3-VL-2B provider (`QwenLlmClient`, llama.cpp JNI), with Gemini Nano
  (`NanoPromptClient`, foreground-gated) as the text fallback and Gemma 3 1B int4 as
  download fallback. `OnDeviceModelManager` verifies the language GGUF in `filesDir/models/`
  (about 1.11 GB; the 445 MB vision projector `mmproj` is only downloaded and verified when
  `BuildConfig.ARABIC_VL_EXPERIMENT` is enabled) using URL/SHA-256 configuration in `gradle.properties`.
  Legacy Gemma type aliases/qualifiers remain for compatibility. Native compilation
  requires NDK 27.2.12479018 + CMake 3.22.1 in the SDK; `-Pnemory.skipNativeForTests=true`
  skips it for test builds and stamps the app versionName with `-nonative` (plus
  `BuildConfig.NATIVE_RUNTIME_OMITTED`) so such APKs are never mistaken for production.
  Text inference validated on-device (SM-T975) via `LlamaBridgeOnDeviceTest`.
  Multimodal vision on CPU was benchmarked on SM-T975 (taking ~50 min for a 768x1024 receipt, pinning CPU >400%);
  full CPU vision is therefore hardware-gated and disabled for production use, with Qwen3-VL-2B serving
  as an on-device text LLM over deterministic OCR evidence.
  `ArabicScriptCoverage` + `ArabicDocumentTranscriber` add an experimental VL
  transcription path for Arabic documents (superseded for normal use by the PaddleOCR pass), gated by
  `nemory.arabicVlExperiment` (default false); extracted values must appear verbatim
  in the VL transcription.
  `QwenLlmClient.supportsImageInput()` is false unless `nemory.arabicVlExperiment` is set, so
  production captures send images only to Gemini Nano; Qwen reads the OCR text. The selector
  keeps the downloaded model primary for text but falls back to the other ready engine when the
  primary returns nothing (Nano BUSY is retried once after AICore's suggested delay; quota,
  background-use and too-large errors are not). `DeviceLoadGuard` pauses background model work at
  moderate heat or in Battery Saver and user-started bulk enrichment at severe heat; the daily
  insights worker also requires charging. `VaultBrainApplication.onTrimMemory` frees the native
  model through `QwenLlmClient.releaseIfIdle()` and the Arabic OCR ONNX sessions through
  `ArabicTextRecognizer.releaseIfIdle()` (never during an active call; both reload lazily on next use).
  See `docs/on-device-model-practices.md`.
  Hybrid interfaces exist, but the build binds `DisabledCloudAiRuntime`.
- `core/notifications` — `UnifiedAlertManager`, `PersistentCaptureNotificationManager`,
  `GemmaDownloadPromptManager` (one-tap model download prompt for supported
  non-AICore devices; max two prompts, 7 days apart), Vault Reminder scheduling and
  notification actions.
- `core/security` — app lock/decoy mode.
- `sync/drive`, `sync/gmail` — optional sync integrations.

## UI conventions

Shared tokens and primitives live in `core/common/ui/DesignTokens.kt`: `VaultSpacing`
(including `minTouchTarget`, `fabClearance`, `maxReadableWidth`, `maxFocusedWidth`),
`ResponsiveContainer` (centers and constrains width on tablet/desktop), `InfoPill`
(non-interactive labels; never use chips with empty `onClick`), `SectionHeading`
(heading semantics), and `LocalReducedMotion` (provided by `VaultBrainTheme`, which
also syncs system status/navigation bar icon contrast; gate decorative animation on it). Every swipe gesture needs an
accessibility custom action (see `VaultItemCard.accessibilityActions`). Destructive
confirmations use error colors. Swiping an item archives it with Undo, never deletes; do not
put swipe actions inside sideways-scrolling rows. Format dates with `VaultDates`
(`core/common/.../metadata`), which reads date-only values in UTC. Text produced by
`DailyIntelligence` comes from `InsightCopy` (`core/ai/rag`, English and Arabic resources),
never from literals. Lens names come from `lensTitleRes`/`lensDisplayName`
(bilingual), not the English `lensTitle` fallback.
Two-line top bars (title + subtitle) pass `rememberTwoLineTopBarHeight()` as
`expandedHeight` and keep each line to `maxLines = 1` so nothing clips at large font
scales. App-owned bookkeeping keys in item metadata (`media_mime_type`, `enrichment_*`,
`ai_*`, share provenance) are hidden from cards and the detail screen via
`MetadataFields.isInternalKey`; add new internal keys there. Chat text uses
`TextDirection.Content` (`withContentDirection()`) so mixed-language answers keep
correct punctuation in either UI direction.
Lens showcase cards that are not derived from the user's own data (sample trip, NYC
weather/holidays, air quality, FDA recall card, sample spending) are Demo Mode only and
must not fetch or display for real users; never fall back to sample values for a real
item. The real-user counterparts are computed on-device from the user's own items by pure
builders that live once in KMP `shared/src/commonMain/.../shared/lens` and serve both
platforms: `VaultTripBuilder` (next trip, route, passport six-month check),
`VaultMoneyInsights` (this month's spend per bucket in one currency, warranties) and
`VaultMedications` (saved prescriptions; no refill date unless one was saved). They take a
platform-neutral `LensItem`; each platform has exactly one mapping into it, because the
metadata keys differ: Android `VaultItem.toLensItem()` + `monthWindow()` in
`core/common/.../lens/LensItemMapping.kt` (`total`, `currency`, `purchase_date`), iOS
`IosLensMapping` (commonMain, `Total Amount`, `Currency`, `Date`, `Document Type`) with
`IosLensInput` (iosMain: `NSDateFormatter` dates, `NSCalendar` month window). Change a rule in
the shared builder and its `shared/src/commonTest` tests (run on the JVM and by
`:shared:iosSimulatorArm64Test`), never in a lens screen or Swift view. They show a card only when the vault has the data. A real user with an empty Travel, Money or Health lens sees `LensEmptyCard` (`DesignTokens.kt`: what will appear, one add button) instead of zero-value tiles; Money's "tax eligible" total is Demo Mode only (real users get a CSV export card with a record count, since summing every amount would mix currencies). iOS calls the same shared builders (`FinancialAnalyticsHub.swift`, `TravelTripHub.swift`, `HealthHubView.swift` compute in the bridge callback and hand Sendable values to the views) and keeps `VaultCurrency` (`iosApp/iosApp/VaultCurrency.swift`) only for formatting: the Finance hub totals this calendar month in its most common currency and discloses the rest, an amount with no currency marker is a plain number (never assumed to be dollars), and a trip total paid in several currencies lists each one. Passports, insurance and warranty cards are filed under Bureaucracy, so `LensDetailViewModel` (and the iOS hubs) also pass Bureaucracy items to Travel and Money as `relatedItems`/`documents`, used only for readiness and warranty checks. Home lists a Life hubs row (lenses with saved items, after collections) that opens `lens/{lensId}`. Model-layer types (e.g. `CaptureSuggestion`) carry data, not English copy; resolve
text in the UI with string/plural resources.

iOS (`iosApp`, native SwiftUI, project generated by XcodeGen in CI). XcodeGen regenerates
`Info.plist` from `project.yml` `info.properties`, so plist keys edited only in
`iosApp/Info.plist` are lost in CI builds; declare them in `project.yml`. In particular
`UILaunchScreen` must stay there, or iOS runs the app letterboxed in legacy 320x480
compatibility mode. Use
`.scaledFont(size:weight:design:)` (`ScaledFont.swift`) instead of fixed
`.font(.system(size:))` so text follows Dynamic Type; it renders identically at the
default size. Fixed sizes remain only for decorative/hero glyphs (32pt+) and the
size-constrained Live Activity / App Intent views. Every icon-only `Button` needs an
`.accessibilityLabel`. `scaledFont` also raises sizes below 11pt (Apple's legibility
minimum) to 11pt. `ScaledFont.swift` also holds the layout helpers: `.minTouchTarget()` (44pt tap area for compact buttons; apply last inside the label), `AdaptiveStack` (a row that becomes a column at accessibility sizes; use it where a title and trailing value would crush each other), `.capsTracking(_:)` (letter spacing for all-caps labels, none in RTL because Arabic letters join) and `nemoryLensDisplayString(_:)` (localized lens name as a `String`). `VaultDisplayText` turns stored values (ISO dates, source types) into readable text, and `UndoBanner` offers Undo after a swipe archives an item. Home has one main action, the docked Scan bar (identifier `homeFloatingCapture`); do not float controls over content. Only an item's title is sent to Apple Reminders, because Reminders can sync through iCloud. Attaching a location to a capture is off until the user turns it on. Segmented pickers with many segments switch to `.menu` at accessibility sizes. iOS is bilingual (en, ar): SwiftUI string literals are looked up in
`Localizable.xcstrings` (keyed by the English text) and permission prompts in
`InfoPlist.xcstrings`; add the Arabic for any new user-facing literal there.
Interpolated literals use the key SwiftUI generates (`String` -> `%@`, `Int` -> `%lld`,
literal `%` -> `%%`); translations must keep the same placeholders and types (use
positional `%1$@` to reorder). Counts use catalog plural variations (English
one/other; Arabic zero/one/two/few/many/other) — write `"\(n) items"`, never build
English plurals inline. Wrap Kotlin-bridged counts (`Int32`) in `Int(...)` so keys use
`%lld`. Components that render caller-supplied text take `LocalizedStringKey`; plain
`String` values in code use `String(localized:)`. `LayoutScreenshotTests` (UI tests)
captures Home, Vault, Collections, Brain and Briefing in Arabic and at the largest
accessibility text size; review them in the `ios-validation-<sha>` CI artifact
(`screenshots/`). It never asserts on layout. The app builds in Swift 6 mode, so a completion closure written inside a `@MainActor` type inherits main-actor isolation and the app aborts if a system framework calls it on a background queue (this was the Reminders launch crash; the compiler does not warn and CI simulators have no Reminders permission). Mark such closures `@Sendable` and do the work in `nonisolated` helpers. Pure iOS logic gets XCTest unit tests in the `iosAppTests` target (hosted in the app, run by the same `xcodebuild test` step); add tests there for new helpers. The emergency medical profile lives in the Keychain via `MedicalProfileStore` (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, migrated once from the old UserDefaults keys); do not put health or identity data in `@AppStorage`. Photo scanning (`PhotoLibraryScanner` in `DayOneEnrichment.swift`) keeps its full history in `PhotoScanHistoryStore`: an append-only, protected file in Application Support (excluded from device backup, like the vault database), migrated once from the old capped UserDefaults key and flushed every 25 photos and at pause, finish and background. It also maps each imported Photos asset to its vault item, so the same photo is never imported twice while that item exists; Reset History clears scans but keeps that map. A history that cannot be read stops the scan rather than counting as empty. Full scans hold only asset identifiers and fetch assets 100 at a time, and scans pause at serious heat or in Low Power Mode. Entering Decoy Mode calls `clearForDecoyMode()`, which clears discoveries, counts and status at once and moves `scanGeneration` on, so work still finishing from an older scan cannot publish. With auto-import off, a discovered document stays out of the scan history until it is imported or dismissed, so a restart cannot lose it and no OCR text is written to disk. When `VaultRepository.addCapturedItem` finds the document already in the vault, `CapturedItemResult.unusedImageUri` names the new image copy and `IosVaultBridge` deletes it; an image any item refers to is never returned there. Vault content is never indexed into Spotlight or Android system search (it would bypass the app lock), and HealthKit is read-only, so do not declare `NSHealthUpdateUsageDescription`. Apple Foundation Models calls (`AppleIntelligenceBridge`) use guided generation (`@Generable`) rather than parsing free text, never raise an item's confidence, and skip mostly-Arabic text because Apple Intelligence has no Arabic. Model options and the recommended next steps for both platforms are in `docs/native-models-2026-12.md`.

## Navigation

Single-activity Compose nav (`VaultBrainNavGraph`). Three bottom tabs: Today (`home`),
Vault (`search`), Brain (`brain`, optional `?query=` prefill from the Today composer —
prefill only, never auto-sends). Top-level tabs have no Up arrow. Lens add buttons open
`capture?lens=<lensId>`. Capture is a modal route (`capture?imageUris&text&lens&source`,
slides up). Other routes: `auth_gate`, `onboarding`, `settings`, `review`,
`detail/{itemId}`, `collections`, `collection/{collectionId}`, `lens/{lensId}`.

## Personal collections (P0, manual-first)

User-facing organization comes from the user's own `PersonalCollection`s, not from the
internal lens taxonomy. Collections were introduced in Room schema v11:
`personal_collections` +
`personal_collection_memberships` (many-to-many, composite PK, duplicate memberships
ignored, membership FKs cascade on collection/item delete — items are never deleted by
collection removal). Removal is soft archival (`archivedAt`); archived collections keep
memberships and can be restored. `PersonalCollectionSource` is `USER` (P0) or
`SYSTEM_SUGGESTED` (reserved, unused). All access goes through `VaultRepository`
collection APIs, which hide everything in decoy mode. Home and the vault browser put
collections first; fixed lens IDs remain only as internal metadata and in the
specialized `lens/{lensId}` feature screens. P0 has no semantic/AI collection
matching — do not insert suggestions into the membership table.

## Capture pipeline

1. Input arrives via camera, gallery, paste, voice, or external share.
2. `MediaVaultStorage.import()` copies shared media into app-private storage.
3. `CaptureViewModel.analyze()`:
   - PDF pages are rendered **once** (`renderPdfPages`); page 1 doubles as the vision
     preview. Plain images are decoded once at a 2400 px cap and reused for OCR + vision.
   - OCR runs raw + contrast-enhanced passes **concurrently** through the shared
     `TextRecognizer` (`recognizeBestDocument`), with a conditional 90°/180°/270° retry.
     ML Kit's installed recognizer is Latin-script only. `ArabicTextRecognizer` (`core/ai/vision`)
     runs PaddleOCR PP-OCRv5 (detector + Arabic recognizer, ONNX in `assets/ocr`, Apache-2.0) on the
     same bitmap at the same time and `ArabicOcrPostProcess.merge` appends its Arabic lines after the
     Latin text (Latin stays first so parsers see the same input). The recognizer reads in visual
     order; `toLogicalOrder` restores reading order. Mixed Arabic/Latin lines are read reliably only
     for their Arabic part, which is why Latin comes from ML Kit. The ONNX Runtime library ships for
     arm64-v8a and x86_64 only; elsewhere the pass reports unavailable and capture continues. Models
     are regenerated reproducibly by `tools/ocr-models/convert.sh` (workflow `ocr-models.yml`).
   - `VisionAnalyzer.analyze()` runs colors/labels/barcodes/classifier concurrently.
   - `HeuristicExtractor` merges OCR text, barcodes, vision objects, and the neural
     classification into metadata/lens tags/confidence.
4. Experience suggestion via `ExperienceKeywordLibrary.quickScore` (runs on
   `Dispatchers.Default`; auto-select above the threshold).
5. User reviews/edits; `save()` persists with `extractionState = COMPLETE`,
   `indexingState = PENDING`, schedules alerts, and enqueues `DeferredAnalysisWorker`.
   Model confidence never bypasses review. Enrichment preserves omitted metadata and
   app-owned Share provenance; explicit skip is persisted as `SKIPPED_PRIVACY`.
   Invalid model classification/title responses are rejected. Classification corrections
   replace the obsolete automatic lens and do not inherit the old classification confidence.

### Deferred share flow

The current exported `ShareActivity` validates incoming text/URL/image/PDF shares,
shows `ShareReviewScreen`, converts accepted content to `CaptureInput`, and continues
through `CaptureFlowScreen`. The input preserves `targetCollectionId`,
`provenanceMetadata`, and `skipLlmEnrichment`; provenance can retain `ANDROID_SHARE`,
source package, URL, and received time. The separate `ShareIngestionViewModel` placeholder pipeline
and `DeferredAnalysisWorker` remain available for deferred ingestion: media may be
saved with pending extraction, claimed from the indexing queue, analyzed, embedded,
and completed with WorkManager retry/backoff. Do not assume the visible ShareActivity
flow and the placeholder API are the same path when changing or testing them.

### Embeddings

`VaultEmbeddingGenerator` (feature/capture) is the indexing entry point for the vector
store. Per item it stores up to three 100-dim, L2-normalized `VaultEmbedding` rows via
`VectorStore.putEmbeddingsForItem`: `ocr_text` (raw OCR, capped) and `summary` (title +
summary + metadata in `RagEngine.buildPrompt`'s labeled record layout). The old
grayscale pseudo-image embedding is disabled and must not be re-enabled; a real,
licensed semantic image encoder needs a compatible separate index. `PostSaveDuplicateDetector`
only queries `ocr_text`/`summary`. Embedding failures are logged and never fail the
item — it stays searchable via FTS. `EmbeddingBackfillWorker` (unique work
`embedding_backfill`, `KEEP`, enqueued from `VaultBrainApplication`) embeds items that
have no rows in the vector store. It records `TextEmbeddingModel.modelId`; when the id
changes it clears every item and collection vector first (`VectorStore.clearAll`) and
re-embeds the vault, because vectors from different models are not comparable. Change
`modelId` whenever the text model or its output changes.

**Vector-store threat model:** embeddings are stored in the app-private ObjectBox
sandbox. They benefit from Android sandbox isolation and decoy-mode suppression, but
they are not encrypted at rest with an application-managed key. This is a deliberate
trade-off for local search performance; the settings privacy summary discloses it.

### How iOS sorts photos and screenshots

`DocumentIntelligenceService.analyze` reads text, barcodes and image labels with Vision, then sorts.
- All text reading goes through `TextReader`. It lists `ar-SA` first (with `en-US` first Vision returns
  no Arabic), uses `RecognizeTextRequest` on iOS 18+ because `VNRecognizeTextRequest` can stall or
  silently return nothing on iOS 27, and limits every attempt in time. Do not call Vision OCR directly.
- `CaptureClassifier` (KMP `shared/.../intelligence`) holds the bilingual sorting rules for every iOS
  import path. A category needs a phrase typical of the document plus another sign, or several signs;
  otherwise the item is `GENERAL`. Never let one everyday word or a price decide. Add each real
  mistake to `CaptureClassifierTest`. `KeywordDictionary` lists household goods and is not for sorting.
- `PhotoSubject` names pictures from Vision's labels. Pictures without text are `GENERAL`; `MEDIA` is
  shown as "Watchlist" and is only for films, books and recipes.
- What Vision sees in the photo is passed to the classifier as one more sign (a medicine box, a receipt).
- Apple's on-device model decides only what the rules find unclear (`resolveCategory`). From iOS 27 it
  is also shown the image; that code compiles only with Xcode 27 (`#if compiler(>=6.4)`). It has no
  Arabic, so Arabic lines are never sent and Arabic documents keep their own title.
- The scanner reads full-quality images; the quick preview is only a fallback for iCloud photos.

### Deleting an item

Delete removes the row, its queued alerts, its photo or PDF and its search vectors.
`VaultRepository.delete` calls every `DeletedItemCleaner` (Hilt set; `CapturedContentCleaner`
in feature/capture) after the row is gone, and hands over the file only when no other item,
archived or hidden ones included, still uses it (`countItemsUsingMedia`). iOS does the same in
`IosVaultBridge.deleteItem`. `EmbeddingBackfillWorker` also removes vectors whose item no longer
exists. Files left by deletions made before 1.3.7 are not cleaned up automatically.

### Stored photo addresses

Modules that cannot depend on feature/capture read and write vault media through
`VaultMediaStore` (core/common); never read files in `vault_media` directly, they are encrypted.
Coil maps `file://` addresses to `File` before choosing a fetcher, so `VaultMediaFetcher.Factory`
must stay registered for `File`. On iOS the app's folder can move when the app updates:
items keep the path saved at capture, and the shared repository resolves it with
`currentMediaPath` whenever it is read, so never use the stored column directly.

## Backup and Gmail integration

`sync/drive/DriveBackupManager` implements portable SAF export/import, not direct Drive
API sync. Archives use a user passphrase, PBKDF2-HMAC-SHA256, AES-256-GCM, a
checkpointed, transactionally stable SQLCipher snapshot plus its re-wrapped key, and private media.
Restore validates and stages entries, closes Room before creating its rollback copy,
and requires an app restart.
Snapshots use `sqlcipher_export` in a transaction on a separate connection and retain
Room schema identity/version. Import requires the current schema. Key ciphertext is
staged under its final basename, verified, and atomically installed; unreadable keys
are never silently regenerated. Legacy `.tmp`-authenticated keys are recovered when possible.
`PortableNemoryBackupManager` writes the `.nemorybackup` file shared with iOS. It includes
decrypted photos up to a memory budget; photos that do not fit, and PDFs, are counted and
reported on screen (`PortableExportResult.filesLeftOut`), never dropped silently. Restored
photos are encrypted again through `VaultMediaStore`.

`sync/gmail/GmailConnector` is a read-only connector foundation with sanitization,
bounded local retention/polling, decoy isolation, and Today/Brain context. Its default
`GmailDataSource` is intentionally unconfigured. Do not add fake email records or claim
Gmail works until verified production OAuth credentials and the `gmail.readonly` consent
flow exist. The current settings control is disabled and explicitly reports Gmail as
not configured.

## Experience taxonomy (two tiers)

- `PersonalExperience` with `parentId`: primaries (`parentId == null`) are the
  high-frequency experiences; sub-experiences point to their closest primary.
- `ExperienceDefinitions.resolvePrimary(id)` walks to the primary;
  `effectiveLensId(id)` returns the experience's lens or its primary's lens.
- Suggestions use `ExperienceKeywordLibrary.quickScore` over `COMPILED_GROUPS` — ~944
  precompiled, boundary-aware regexes compiled once per process (warmed up in
  `VaultBrainApplication.onCreate`). **Do not compile regexes per call**; add keywords to
  the existing groups instead.

## Lens model

`primaryLensId` is the single primary lens used for counts/ordering; `lensTags` is the
full tag set used for browsing (`observeByLens` matches `primary_lens_id` first, falling
back to `lens_tags` when null). `primaryLensId == null` means General (unassigned).

## Metadata display

`core/common/ui/MetadataFields.kt` defines per-`Classification` priority key lists and
human labels; vault cards and the detail screen order metadata through it.

## AI gating

Everything deterministic (OCR, heuristics, keyword scoring, vision) runs on-device,
always, and produces the base item. On-device LLMs are an optional enrichment layer on
top (categorization/details/highlights for capture, Brain answers, briefing): Tier 1
Gemini Nano (AICore / ML Kit Prompt API), Tier 2 downloadable Gemma 3 1B for
non-AICore devices with ≥4 GB RAM. Any LLM failure leaves the heuristic item
untouched. The current build wires `DisabledCloudAiRuntime` and cannot send vault
content to cloud AI. Any future implementation would require explicit per-request
consent plus updated privacy and store disclosures.

## External context, Calendar, and reminders

`VaultItem` is durable user-saved content; `ExternalRecord` is bounded connector-owned
context and is never silently promoted to the vault. Room schema v14 contains
`external_connections`, `external_records`, and `vault_reminders`; v15 adds non-unique
indices on `vault_items` (`primary_lens_id`, `is_archived`, `is_stealth`, `created_at`);
v16 adds indices for the worker queue and reminder columns (`enrichment_state`,
`indexing_state`, `needs_review`, `expiry_date`).
All access is decoy-aware.

Calendar is the most complete live connector. It requests `READ_CALENDAR`, lets the
user select calendars, caches events from 30 days past through 90 days future, and
periodically syncs approximately every 6 hours. Disconnect or permission revocation
clears locally cached Calendar records. Nemory does not request `WRITE_CALENDAR`;
creation launches the system Calendar editor with prefilled data for user confirmation.

Health Connect is planned but disabled for v1.1.1. The production path contains no
Health Connect manifest permissions, settings permission flow, connector registration,
or worker scheduling. Treat enabling it as a future product/release decision, not a
debugging change.

Vault Reminders are local records with scheduled/snoozed/completed/dismissed state and
optional links to a vault item, external record, or personal collection. WorkManager
schedules one-time notifications with open, snooze-15-minutes, complete, and dismiss
actions. `VaultReminderManager.reopen(previous)` undoes a completion (Today's
"Reminder completed" snackbar Undo): it only acts while the reminder is still COMPLETED
and reschedules only a future due time, so overdue reminders are not re-fired. Today combines reminders and selected Calendar events deterministically; this
ordering does not require an LLM.

## Conventions

- **Free & Keyless APIs Only:** All live network features (weather, air quality, currency, public holidays, drug recalls, asset rates) MUST strictly use 100% free, open, public, keyless APIs (Open-Meteo, Frankfurter, Nager.Date, OpenFDA, CoinGecko public tier, system platform URL intents). Never introduce paid APIs, billing credit card requirements, or subscription-gated external web services.
- All user-facing strings bilingual: `values/strings.xml` (EN) + `values-ar/strings.xml` (AR).
- Minimal, surgical edits; match the surrounding style.
- Build: `./gradlew :app:assembleDebug` (on Windows use `gradlew.bat`).
- Native libraries must support 16 KB memory pages (a Google Play requirement):
  `python scripts/check_page_size.py <apk>`. CI runs it on the release APKs.
- Unit tests: `./gradlew :core:database:testDebugUnitTest :feature:capture:testDebugUnitTest :core:ai:vision:testDebugUnitTest :core:ai:heuristics:testDebugUnitTest`
- Windows CI / local verification: Gradle on Windows can hit incremental-build corruption and file-lock races when `clean`, `assemble`, and `lint` run concurrently. Run verification commands sequentially, or with `--max-workers=1`, and avoid `clean` while another Gradle process is active.
