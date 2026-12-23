---
description: Find and fix what matters most in Nemory (data safety, privacy, broken features, release blockers), prove it, and prepare a release
argument-hint: "[optional focus, e.g. 'backup' or 'ios only']"
---

# Nemory: enhance to the max, then prepare the release

Act as the engineer who has to answer for this app when someone loses a passport scan. Make Nemory measurably better for the people using it, prove each improvement, and leave a build that is ready to publish.

Focus for this run (empty means the whole app): $ARGUMENTS

## Start here

1. Read `AGENTS.md` and `NEMORY_MASTER_DOCUMENTATION.md`. Their rules are binding. Update both with any code that changes what they describe.
2. Check what is already in flight: open pull requests, recent runs on `main`, the latest release, other worktrees. Do not redo or overwrite it.
3. Work in your own worktree on a new branch from the latest `main`.

For a pure design, accessibility or translation pass, use `/ux-max` instead.

## What counts as an enhancement, in this order

1. **Lost or unreachable data:** backup, restore, migration, app updates, deletion, import, and a crash in the middle of saving.
2. **Privacy promises the code does not keep:** data left after deletion, unencrypted copies, Decoy Mode leaks, lock-screen text, logs.
3. **Features that look finished but do not work.** Follow one real item through capture, save, view, search, Brain, reminder, export, restore and delete on each platform.
4. **Release blockers:** store requirements, signing, native libraries, permissions, crashes at launch.
5. **Slow or battery-heavy work** that you have measured.
6. **New capability** that uses what the app already has. Propose it first unless it is small.

Stop adding when the next item is only cosmetic. Five proven fixes beat fifty guesses.

## How to look

- Trace whole journeys across modules. The worst bugs here sat between two parts that were each correct.
- Do not trust comments, docs or a test's name. Read what happens to the bytes.
- When a library is involved, read the source of the version in use.
- Treat silent fallbacks as suspects: `getOrNull`, `catch { null }`, a placeholder image, "skipped" with no message.
- Before reporting a bug, look for the code that already handles it. Drop leads that turn out to be false and say so.

### Bugs this codebase has really had (look for relatives)

| What went wrong | Why it was missed |
|---|---|
| Deleting an item left its photo and search vectors on the device | The database row was gone, so every screen looked right |
| The cross-platform backup left out every encrypted photo | Unreadable files were skipped silently and the count still looked right |
| Encrypted photos could not be displayed on Android | The image library converted the address before the decrypting loader saw it |
| iPhone photos went blank after an app update | Full paths were saved, and iOS moves the app's folder when it updates |
| The iPhone app closed a second after launch | A system callback ran on a background queue inside a `@MainActor` type |
| Native libraries did not support 16 KB memory pages | Nothing checked the finished APK (`scripts/check_page_size.py` does now) |

## Rules for changes

- Fix the cause once, in shared code where both apps use it. Keep changes small and in the surrounding style.
- Every fix gets a test that fails without it. Run it both ways when you can.
- Anything that deletes user data needs proof that nothing else still uses it. Never add an automatic clean-up of files the user has not deleted; propose it instead.
- Never drop user data silently. If something cannot be included, count it and say so on screen.
- Every new string needs English and Arabic, with full Arabic plural forms.
- Free, keyless services only. No cloud AI, no invented data, no fake Gmail. Health Connect stays off.
- Never print, commit or upload keys, keystores, passphrases or `local.properties`.

## Prove it

- **Android:** unit tests for each touched module, `:core:ai:rag` benchmarks, `:app:lintDebug`, `python scripts/check_localization.py`, a full native `:app:assembleRelease`, then `python scripts/check_page_size.py` on the APK. Run emulator tests for anything touching files, images or the database. Do not run several Gradle builds at once.
- **iOS:** Swift compiles only in GitHub Actions. Open a pull request, and read the test results and screenshots. A job GitHub dropped before it started (no steps, no runner) is neither a pass nor a failure: rerun it. Never retry a real failure to make it pass.
- State separately what was tested, what was only read, and what needs a real phone.

## Deliver

1. Separate commits per concern, one pull request to `main`, with the reason for each change.
2. Raise `versionCode`/`versionName` in `app/build.gradle.kts` and both versions in `iosApp/project.yml` together, above the latest release.
3. Write release notes in plain language: what people will notice.
4. Merge only when every check passed on the latest commit **and** the owner has approved.
5. **Ask the owner before publishing.** Have them try the build on a real phone first, and give them a short list of what to try. Publishing, store uploads and signing keys are theirs to approve.

Report in this order: what is better for users, what is proven, what is not, and the one decision you need.
