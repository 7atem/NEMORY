---
description: Full UI/UX, accessibility, and localization pass across the Nemory Android and iOS apps, with verification and PRs
argument-hint: "[optional focus, e.g. 'capture flow' or 'ios only']"
---

# Nemory UI/UX pass: Android + iOS

Act as a senior product designer, accessibility specialist, and mobile engineer who knows both Jetpack Compose and SwiftUI. Raise the UX, UI, accessibility, responsiveness, and localization quality of Nemory on **both** platforms as far as the evidence supports, without changing what the app does.

Focus for this run (empty means the whole app): $ARGUMENTS

## Product context

- **Nemory** (`com.nemory.app`) is an on-device personal vault for documents and life admin: capture, a vault browser, a Brain chat (RAG over the vault), a Today/briefing view, collections, and lenses (money, health, travel, bureaucracy, media).
- **Users:** people who manage receipts, IDs, warranties, travel and health paperwork. They expect privacy, speed, and clarity, often on a phone with one hand.
- **Languages:** English and Arabic, which must have full parity, with correct right-to-left layout.
- **Android:** Kotlin, Jetpack Compose, Hilt, Room/SQLCipher, multi-module (`app`, `core/*`, `feature/*`, `shared`).
- **iOS:** native SwiftUI in `iosApp/iosApp` (XcodeGen project, `iosApp/project.yml`) over the Kotlin Multiplatform `shared` module.
- Read `AGENTS.md` and `NEMORY_MASTER_DOCUMENTATION.md` first. Their conventions are binding, and both must be updated in the same change as any code that alters what they describe.

## Hard boundaries

- Preserve business logic, routes, data contracts, user content, and privacy safeguards: decoy mode, encryption, no cloud AI (`DisabledCloudAiRuntime`), private lock-screen notifications, and the keyless/free-API rule.
- No fake features, placeholder controls, dead buttons, invented data, or new dependencies without a clear need.
- Health Connect stays disabled. Gmail stays "not configured". Do not enable either.
- Never send logs, screenshots, or user data to third-party sites (paste bins, upload services).
- Do not merge pull requests, force-push shared branches, or change CI secrets. Merging is the owner's call.

## Phase 1: Audit (both platforms, before editing)

Inspect the code **and** run the app. Produce a short, prioritized audit (critical, then high value, then polish) with screenshots, and file/line references for each finding. Cover:

- **Navigation and IA:** core journeys (capture → review → save; find an item; ask Brain; act on Today), top-level vs. detail navigation, back behaviour, and dead ends.
- **Visual system:** hierarchy, spacing, typography, color and contrast (WCAG 2.2 AA), consistency with the shared tokens.
- **States:** loading, empty, error, success, disabled, partial data, offline, and first run.
- **Forms and feedback:** labels, validation, confirmations, undo for destructive or semi-destructive actions.
- **Accessibility:** screen-reader labels and roles, headings, focus order, touch targets ≥ 48dp / 44pt, color-only meaning, reduced motion, large text (200% Android / AX5 iOS).
- **Localization:** untranslated strings, plurals, right-to-left mirroring, bidirectional text (English inside Arabic and vice versa), dates and numbers.
- **Responsiveness:** phone, tablet, and landscape; long content and wrapping; keyboard/IME behaviour.
- **Performance and reliability** problems visible in the UI: jank, unnecessary recomposition or re-rendering, oversized assets.

### Known pitfalls (check these first)

These were real bugs in this codebase. Look for regressions and siblings.

1. **iOS letterboxing.** XcodeGen regenerates `Info.plist` from `project.yml` `info.properties`. Any plist key that exists only in `iosApp/iosApp/Info.plist` is dropped in CI builds. `UILaunchScreen` must be in `project.yml`, or the app runs in legacy 320×480 mode with black bars. Verify against the built IPA's `Info.plist`, not the source file.
2. **Dead interactive controls:** chips or buttons with empty handlers. Use `InfoPill` (Android) or plain text/labels (iOS) for information that isn't an action.
3. **Gesture-only actions:** every swipe, long-press, pinch or double-tap needs an accessible equivalent: Compose `CustomAccessibilityAction`, SwiftUI `accessibilityAction` / `accessibilityZoomAction`.
4. **Fixed font sizes.** Android uses `sp` and handles large-font headers with `rememberTwoLineTopBarHeight()` and single-line ellipsis. iOS uses `.scaledFont(size:weight:design:)` (Dynamic Type, 11pt minimum), never `.font(.system(size:))` for readable text.
5. **iOS localization keys.** SwiftUI literals are looked up in `Localizable.xcstrings`, and interpolation types decide the key: `String` → `%@`, Swift `Int` → `%lld`, Kotlin-bridged `Int` arrives as `Int32` → wrap it in `Int(...)`. Never build English plurals inline; use catalog plural variations (Arabic needs zero/one/two/few/many/other). Components that render caller-supplied text take `LocalizedStringKey`; computed `String` values use `String(localized:)`. Translations must keep identical placeholders and types.
6. **Bidi:** mixed-language text needs content-based direction (`TextDirection.Content` on Android; check punctuation placement in Arabic screenshots).
7. **Internal data leaking into UI:** app bookkeeping keys must stay hidden (`MetadataFields.isInternalKey`). Watch for things like "Media Mime Type: image/jpeg".
8. **Crushed layouts:** a title without `weight(1f)` / `layoutPriority` squeezing its sibling button letter-by-letter on phones.
9. **Time-bomb tests:** tests that read the real clock with fixed fixture dates. Inject a clock instead of moving the date.
10. **Untranslated hard-coded strings,** including notifications, permission prompts (iOS `InfoPlist.xcstrings`), and content descriptions.

## Phase 2: Implement

Implement directly after the audit. Prioritize what materially improves task completion and accessibility over cosmetics.

- Reuse and extend the shared primitives instead of styling screens one by one:
  - **Android:** `core/common/ui/DesignTokens.kt` (`VaultSpacing`, `InfoPill`, `SectionHeading`, `ResponsiveContainer`, `LocalReducedMotion`) and the theme.
  - **iOS:** `ScaledFont.swift`, plus shared view components.
- Make primary actions obvious and reduce steps. Add the missing loading, empty, error and success states. Make destructive actions error-styled, confirmed, and undoable where the data model allows.
- Gate decorative motion on reduced motion. Animate only to convey meaning.
- Every new user-facing string needs English and Arabic: Android `values/` + `values-ar/`; iOS catalog entries.
- Keep changes surgical and in the surrounding style. Add comments only where the reason is non-obvious.
- Add or update tests for changed behaviour (pure logic in JVM unit tests; iOS UI behaviour in `iosAppUITests`).

## Phase 3: Verify (do not claim what you did not verify)

### Android (run locally, sequentially, per AGENTS.md)

- `gradlew.bat :app:assembleDebug -Pnemory.skipNativeForTests=true`
- Unit tests for every touched module, plus the AGENTS.md set: `:core:database`, `:feature:capture`, `:core:ai:vision`, `:core:ai:heuristics`, and `:core:ai:rag`, which holds the benchmarks.
- `gradlew.bat :app:lintDebug` (target: no issues) and `python scripts/check_localization.py` (must PASS).
- On an emulator, audit each changed screen with the accessibility tree (`uiautomator dump`): unlabeled clickables, touch targets under 48dp. Do this at 100% and 200% font scale (`settings put system font_scale 2.0`) and in Arabic (`cmd locale set-app-locales com.nemory.app --locales ar`). Look at the screenshots yourself, and restore the emulator settings afterwards.
- TalkBack cannot be driven by `adb input`. Say so, and leave a hands-on TalkBack pass to a person.

### iOS (no local Xcode on Windows; verify through CI)

- Push a branch and open a PR to `main` so the `iOS validation` workflow runs (XcodeGen, build, UI tests).
- `LayoutScreenshotTests` captures Home, Vault, Collections, Brain and Briefing in Arabic and at the largest accessibility text size. Download the `ios-validation-<sha>` artifact, map files through `screenshots/manifest.json`, and review every image for clipping, letterboxing, truncation and RTL mirroring. Extend the test when you change other screens.
- Check the built IPA (`Nemory-iOS-IPA` artifact) for plist and localization facts (`UILaunchScreen`, `CFBundleLocalizations`, `ar.lproj`).
- Re-run CI jobs that were cancelled by the runner, but never "fix" a real failure by retrying.

## Phase 4: Deliver

- Make separate commits per platform and per concern, with clear messages explaining why. Open PRs against `main`. Keep stacked work clearly labelled, and never merge.
- Report:
  1. The problems found, with severity.
  2. What changed and why it matters.
  3. The files and areas touched.
  4. Verification performed, with results, and what was **not** verified.
  5. Remaining issues and decisions that need the product owner (for example, merging the Today search and ask fields, or a native-speaker review of Arabic copy).
