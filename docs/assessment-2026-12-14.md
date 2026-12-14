# Nemory — Full Assessment, iOS and Android

**Date:** 14 December 2026
**Scope:** the `main` branch at `d504912`, plus open PR #14 (iOS money and medication fixes).
**Method:**
- read the code and the project configuration;
- ran Android checks on a Pixel 9 Pro emulator in English, in Arabic and at 2× text size, with an empty vault and with sample data;
- reviewed the CI history.

Nothing was tested on a physical phone, and nothing was tested with TalkBack or VoiceOver running.

---

## 1. Verdict

Both apps are in good shape for a **private beta**. They are not ready for a **public store launch** yet.

**What is strong:**
- The architecture.
- The privacy design: on-device only, no cloud AI, decoy mode, encrypted vault.
- The Android test suite.
- Bilingual support.
- CI, which has been green on every merge.

**What blocks a confident public launch:**
1. Nothing has been checked on real devices or with screen readers.
2. iOS has almost no automated tests of its logic.
3. The same business rules are written twice, once per platform, and they have already drifted apart.
4. Some sensitive iOS data sits outside the encrypted vault.

| Area | Android | iOS | Notes |
|---|---|---|---|
| Architecture and code health | **A-** | **B** | Android: 28 Gradle modules, clear layering. iOS: about 18k lines in 29 large files (several over 1,000 lines). |
| Privacy and security | **A-** | **B** | Encrypted Room DB, decoy isolation, no cloud AI on either. iOS keeps the medical profile in UserDefaults. |
| Automated tests | **A-** | **D** | Android: 625 JVM tests and 42 instrumented tests. iOS: 6 UI test functions and no unit test target. |
| Real-user honesty (no fake data) | **A** | **B+** → **A-** after PR #14 | Demo data is gated. iOS totals were mixing currencies until PR #14. |
| UX and visual polish | **B+** | **B+** | Six UX passes merged. Checked on the emulator and in CI screenshots only. |
| Accessibility | **B+** | **B** | Android audit: no unlabeled controls, 48dp touch targets. iOS: Dynamic Type and labels, but never run with VoiceOver. |
| Localization (EN/AR) | **A-** | **A-** | 100% key parity and plural rules. No native-speaker review yet. Arabic **OCR** is Latin-only. |
| On-device AI | **B** | **B-** | Android: Qwen3-VL text LLM (1.55 GB download), with CPU vision off. iOS: Apple Intelligence bridge, device-gated. |
| CI and release pipeline | **A** | **A-** | Every main run green. The release APK and IPA build. iOS CI takes about 50 minutes. |
| Store readiness | **B-** | **C+** | See §4. |

---

## 2. By the numbers

| | Android | iOS | Shared (KMP) |
|---|---|---|---|
| Production code | ~52,000 lines of Kotlin across 28 modules | ~18,000 lines of Swift in 29 files | ~6,600 lines of Kotlin |
| Automated tests | 126 JVM test files (625 tests); 29 instrumented files (42 tests) | 2 UI test files (6 tests: smoke plus layout screenshots) | 4 test files |
| Room schema | v20, with 13 migration tests on device | Same Room DB through KMP | — |
| Min OS / target | minSdk 29, target/compile 36 | iOS 17.0 | — |
| CI | `android.yml`: verify + migrations | `ios.yml`: KMP and UI tests + Release IPA | — |
| Leftover TODOs | QNN/NPU probe; AppSearch indexing stubs (3) | none | — |
| Unsafe `!!` / force-unwraps | 38 `!!` in Kotlin main | 0 `try!` / `as!` | — |

---

## 3. Strengths worth protecting

- **Privacy by construction.**
  - `DisabledCloudAiRuntime` is wired, so vault content cannot reach cloud AI.
  - Only free, keyless public APIs are used, and only in Demo Mode for sample cards.
  - `allowBackup=false` on Android; `NSFileProtectionComplete` on iOS.
  - Widgets and notifications never show vault content on the lock screen.
- **Decoy mode is applied deeply:** in the repositories, the vector store, media storage, item detail, Today, backups and iOS Siri intents.
- **Honest real-user experience:**
  - Since PRs #11–#14, every rich card (trip, spending, warranties, medications) is built from the user's own items.
  - Users with no data see a clear first step instead of sample data or zeros.
- **Grounded AI.** `ClaimVerifier` rejects answers whose citations are not verbatim. On top of that:
  - a 100-case benchmark passes in full;
  - 43 messy real-world scenarios pass in full.
- **Bilingual from the ground up:**
  - RTL mirroring;
  - full Arabic plural categories on both platforms;
  - Arabic numerals are normalized when amounts are parsed;
  - content-direction text, so "500 mg" reads correctly in Arabic.
- **Accessible layouts:**
  - 48dp/44pt touch targets;
  - reduced-motion support;
  - large-text layouts that stack instead of clipping (checked on Android at 2×);
  - a screen-reader action for every swipe gesture.

---

## 4. Findings, most important first

### High

**H1. No real-device or screen-reader verification of the recent UI work.**
- All checks in PRs #9–#14 ran on an emulator (Android) or as CI screenshots (iOS).
- TalkBack and VoiceOver have never been run end to end.
- Hardware matters: camera capture, OCR speed, LLM download and inference, and biometrics all behave differently on real phones.

*Fix:* a one-day device pass on one mid-range Android phone, one iPhone and one iPad, with TalkBack and VoiceOver on, in both languages. Script: onboarding → capture a receipt → Money → Travel → Brain question → decoy PIN → backup/restore.

**H2. iOS has almost no automated tests of its logic.**
- The Finance, Travel, Health and Deliveries engines are tested only by compiling.
- The only iOS tests are 6 UI tests (a smoke test and layout screenshots).
- Android tests the equivalent logic with JVM unit tests (`VaultMoneyInsightsTest`, `VaultTripBuilderTest`, …).

*Fix:* add an iOS unit-test target, starting with `VaultCurrency`, the spending engine, trip building and medication refill logic.

**H3. The same rules are written twice, and they have drifted.**
- The rules for spending, trips, passport validity and medications exist in Kotlin (`feature/lens-*`) and again in Swift (`*Hub.swift`).
- The drift is real, not hypothetical. Until PR #14, iOS:
  - mixed currencies;
  - showed all-time totals as "this month";
  - labelled unknown amounts as "$";
  - invented 30-day refill dates.

  Android had already fixed all of these.

*Fix:* move the pure builders (`VaultMoneyInsights`, `VaultTripBuilder`, `VaultMedications`) into the KMP `shared` module and call them from Swift. This removes the duplication and gives iOS the existing Android tests for free. It also solves most of H2.

### Medium

**M1. The iOS medical profile is stored in UserDefaults.**
- Blood type, allergies, insurance provider and member ID use `@AppStorage`. They live outside the encrypted vault, and decoy mode can only hide them, not isolate them.
- Today's medication-dose flags also live in UserDefaults.

*Fix:* store them as vault records or in the Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). (This decision is still open from earlier.)

**M2. Arabic OCR is Latin-only on both platforms.**
- Arabic receipts, IDs and prescriptions extract little text.
- The UI is honest about this (bilingual guidance in Review), but Arabic-first users will feel it most.
- The experimental Qwen-VL Arabic path is off: CPU vision is too slow (about 50 minutes per image on an SM-T975).

*Fix:* evaluate an on-device Arabic-capable OCR model. Meanwhile, keep the guided manual title and keywords.

**M3. iOS permission strings promise more than the app does.**
- `NSHealthUpdateUsageDescription` ("log health data…") is declared, but HealthKit is requested read-only (`toShare: []`).
- `NSHealthShareUsageDescription` says vitals are synced "into your secure life vault", but they are only displayed.
- App Review checks that permission strings match behaviour.

*Fix:* remove the update key and reword the share string.

**M4. Screen-recording and screenshot protection is off.**
- There is no `FLAG_SECURE` on Android. Vault content can appear in the Recents thumbnails and in screenshots.
- This was disabled at the owner's request.
- It is a reasonable choice for a beta, but for a "vault" product consider at least hiding the Recents thumbnail, or a per-item "sensitive" flag.

**M5. The vector store is not encrypted at rest.**
- This is disclosed in Settings and documented as a trade-off.
- It is acceptable, but it should be named in the store privacy listing.

**M6. Supply chain.**
- `settings.gradle.kts` resolves plugins and Google artifacts through `maven.aliyun.com` mirrors.
- There is no Gradle dependency verification (`verification-metadata.xml`).

*Fix:* use the official repositories in CI or enable dependency verification. (This decision is still open from earlier.)

**M7. Some toolchain versions are dated.**
- Compose BOM `2024.12.01` is two years old. It lacks text auto-size, which forced workarounds in #13.
- Kotlin `2.0.21`.

*Fix:* schedule an upgrade PR with a full CI run.

**M8. Demo data contains a real person's name.** This decision is still open from earlier. Replace it with a fictional name before any public build.

### Low

- **L1.** 38 `!!` in Kotlin production code. Each is a potential crash; audit the ones on IO and parsing paths.
- **L2.** `AndroidSystemSearchManager` is a stub (three AppSearch TODOs), so Android system search does nothing. Either implement it or remove it.
- **L3.** The iOS medication detection matches the substring `"mg"` anywhere in the title or summary, which may misfile items.
- **L4.** `DeliveriesTrackerHub.swift` has an unused sample Amazon email constant (dead code).
- **L5.** iOS files are very large (`TravelTripHub.swift` 1,587 lines; `HealthHubView.swift` 1,277). Splitting them would make review and testing easier.
- **L6.** Housekeeping: about 3.6 GB of stale worktrees and toolchain snapshots sit inside the repo folder (`.claude/worktrees`, `.toolchain-tmp`). They are git-ignored but slow down searches and backups.
- **L7.** Gmail is unconfigured and Health Connect is disabled. Both are honestly labelled; keep them out of store copy until shipped.

---

## 5. Store-readiness checklist

| Item | Android | iOS |
|---|---|---|
| Release build signed, minified, native libraries | ✅ (R8, arm64 + x86_64) | ✅ (Release IPA in CI) |
| Lint / warnings clean | ✅ 0 errors, 0 warnings | — (no SwiftLint) |
| Privacy policy and data-safety form match behaviour | ⬜ needs writing (mention the vector-store trade-off and on-device only) | ⬜ privacy nutrition label |
| Permission strings accurate | ✅ | ⚠ M3 |
| Real-device pass, both languages | ⬜ H1 | ⬜ H1 |
| Screen-reader pass | ⬜ H1 | ⬜ H1 |
| Native Arabic copy review | ⬜ | ⬜ |
| No real personal data in demo content | ⚠ M8 | ⚠ M8 |
| Crash-free beta period (TestFlight / internal track) | ⬜ | ⬜ |

---

## 6. Recommended order of work

1. **Merge PR #14** once its iOS CI passes. *(in progress)*
2. **Owner quick decisions:**
   - the demo name (M8);
   - the iOS permission strings (M3);
   - the aliyun mirror (M6).
3. **Device and screen-reader pass (H1).** This needs a person with phones; it takes about a day.
4. **Move the lens builders into KMP `shared` and call them from iOS (H3).** This also fixes most of H2. Then add an iOS unit-test target for what remains.
5. **Move the iOS medical profile into the vault or the Keychain (M1).**
6. **Toolchain upgrade (M7) and the `!!` audit (L1).**
7. **Internal beta** on the Play internal track and TestFlight for two to three weeks, then public launch.

---

## 7. Status update (same day, after the fix pass)

| Finding | Status |
|---|---|
| H1 Real-device and screen-reader pass | **Open.** Needs a person with phones. The Android audit of labels and 48dp targets on the emulator (Home and five lens screens) found nothing to fix. |
| H2 iOS tests | **Started.** New `iosAppTests` unit-test target, run in CI with the UI tests; it starts with `VaultCurrency` tests. |
| H3 Duplicated rules | **Fixed.** `VaultMoneyInsights`, `VaultTripBuilder`, `VaultMedications` (and `PnrParser`) moved to `shared/commonMain/.../lens` over a platform-neutral `LensItem`, with one metadata mapping per platform. Android and the iOS Finance, Travel and Health hubs call them; their tests moved to `shared/commonTest` and also run in `:shared:iosSimulatorArm64Test`. |
| M1 iOS medical profile | **Fixed.** Moved to the Keychain (`MedicalProfileStore`, this device only, readable only while unlocked), migrated once from UserDefaults, then removed. Today's dose-taken flags stay in UserDefaults (low sensitivity). |
| M2 Arabic OCR | **Open.** Needs a model evaluation. |
| M3 iOS permission strings | **Fixed.** The unused Health write permission is removed; the read string now says exactly what is read and that nothing is written (EN + AR). |
| M4 Screenshot protection | **Unchanged.** Kept off at the owner's earlier request. |
| M5 Vector store disclosure | **Open.** Belongs in the store privacy listing. |
| M6 Maven mirror | **Downgraded to low.** On closer reading, CI never uses the aliyun mirrors (they are skipped when `CI` is set), and locally the official repositories are tried first. Dependency verification is still a nice-to-have. |
| M7 Toolchain upgrade | **Fixed in the toolchain PR.** Compose BOM 2026.12.00, Kotlin 2.3.21, KSP 2.3.15, Compose Multiplatform 1.12.2, kotlinx-serialization 1.10.0, compileSdk 37.1 (targetSdk unchanged). The catalog's old Kotlin 2.0.21 was never in effect: AGP 9.3.2 already forced Kotlin Gradle plugin 2.2.10. The Travel tile stacking stays, because auto-size would shrink text a user enlarged. |
| M8 Real name in demo data | **Fixed.** Replaced with the fictional "Alex Morgan" on Android, iOS and shared; the stale catalog entry is removed. |
| L1 `!!` audit | **Done, no change needed.** Model-output parsing is wrapped in `runCatching`, and every other use follows an explicit null check. |
| L2 System-search stubs | **Fixed by removal.** The unused Android AppSearch and iOS Spotlight managers are deleted. Indexing vault titles there would show them without the app lock. |
| L3 "mg" heuristic | **Fixed.** Now matches a number followed by "mg" (e.g. "500 mg"), not any word containing "mg". |
| L4 Dead sample email | **Fixed.** Removed. |
| L6 Stale worktrees | **Open.** About 3.6 GB under `.claude/worktrees` and `.toolchain-tmp`; the owner should remove these. |

**New finding while fixing M3:** the iOS project declares no HealthKit entitlement (`com.apple.developer.healthkit`). On a real device, Apple Health authorization will fail, so the Health hub's vitals never appear for real users. Adding it needs a paid Apple developer team with the HealthKit capability on the App ID. This is an owner decision.
