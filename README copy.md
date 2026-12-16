# Tidy

A safe, native cleaner for macOS 26 (Apple silicon). It's built with Swift, SwiftUI and Swift Concurrency, and it has no third-party dependencies.

> **Status: unbuilt and untested.** This code was written in an environment without a macOS SDK or a Swift compiler, so it has never been compiled. Expect a round of compile errors on the first build. Most will be small API mismatches (see *Things to check first* below). Fix them in Claude Code, and keep **Dry run** on until the tests pass and a few dry runs look right.

---

## বাংলায় সংক্ষেপে

1. Xcode 26 ইনস্টল থাকতে হবে (macOS 26 Tahoe)।
2. ধাপ ৩ অনুযায়ী Keychain Access-এ একবার "Tidy Local Signing" সার্টিফিকেট বানান, যাতে প্রতিবার বিল্ডের পর Full Disk Access চলে না যায়।
3. টার্মিনালে: `Scripts/test.sh` তারপর `Scripts/build.sh`।
4. `ditto build/Tidy.app /Applications/Tidy.app` দিয়ে কপি করে খুলুন। প্রথমবার আটকালে System Settings → Privacy & Security → **Open Anyway**।
5. Full Disk Access দিন। অ্যাপ নিজেই ধাপগুলো দেখাবে।
6. **Dry run** শুরুতে চালু থাকে, তাই কিছুই মোছে না, শুধু দেখায় কী মুছত। কয়েকবার দেখে সব ঠিক লাগলে Settings থেকে বন্ধ করুন।

---

## 1. Requirements

- macOS 26 (Tahoe) on Apple silicon.
- Xcode 26 or later, with its command line tools selected (`xcode-select -p`).

## 2. Run the tests

```bash
cd Tidy
Scripts/test.sh
```

Every scan and delete test runs in a throwaway folder under the temp directory, never in your home folder. One test moves a fake Xcode archive to the real Trash and then puts it back.

## 3. One-time: a stable signing certificate (recommended)

macOS ties Full Disk Access to the app's signature. With ad-hoc signing, every rebuild looks like a new app, and you have to grant access again. A self-signed certificate keeps the signature stable.

1. Open **Keychain Access**.
2. Choose **Keychain Access → Certificate Assistant → Create a Certificate…**
3. Fill it in:
   - **Name:** `Tidy Local Signing`
   - **Identity Type:** Self Signed Root
   - **Certificate Type:** Code Signing
4. Click **Create**, then **Done**.

`Scripts/build.sh` uses this certificate when it finds it. To use another name, set `TIDY_SIGNING_IDENTITY="Your Name" Scripts/build.sh`. The first time `codesign` uses the key, macOS may ask to allow it; choose **Always Allow**.

## 4. Build

```bash
Scripts/build.sh          # release build into build/Tidy.app
ditto build/Tidy.app /Applications/Tidy.app
open /Applications/Tidy.app
```

You can also open `Package.swift` in Xcode, or run `xcodebuild -scheme Tidy -destination 'platform=macOS,arch=arm64'`. Notifications and Open at Login only work when Tidy runs as the assembled `Tidy.app`, so use `build.sh` rather than `swift run` for real use.

## 5. First launch: Open Anyway

Tidy isn't notarized, so the first launch may be blocked.

1. Open **System Settings → Privacy & Security**.
2. Scroll down to the message about Tidy and click **Open Anyway**.
3. Confirm with your password or Touch ID.

You only need to do this once per signature.

## 6. Full Disk Access

Tidy shows these steps itself on first launch:

1. Open **System Settings → Privacy & Security → Full Disk Access**.
2. Turn on **Tidy**. If it isn't listed, click **+** and choose `/Applications/Tidy.app`.
3. Switch back to Tidy. It notices the change.

Without this access, Tidy still works but can't measure Mail, Safari and some app containers. Those places are listed under "couldn't be read".

## 7. Dry run first

**Dry run is on by default.** Smart Scan, Large Files, Duplicates, Apps and the scheduled clean all check every item and record what they *would* remove, but they delete nothing. History shows these runs with a "Dry run" badge.

Do a few dry runs, read History, and then turn Dry run off in **Settings → Safety**.

---

## What's where

```
Sources/TidyCore/        UI-free engine. Every scan, size, safety and delete decision.
  Engine/PathValidator   The single gate every delete passes (safety rules 1-5).
  Engine/ScanEngine      Runs the rules and builds the scan report.
  Engine/Cleaner         The only code that removes files. Re-validates right before each one.
  Engine/HistoryStore    ~/Library/Logs/Tidy/history.json (never deleted, restore from Trash).
  Engine/Settings        Settings, plus the auto-clean policy (weekly, or below 30 GB).
  Rules/                 One rule per junk type. Add a rule without touching the engine.
  Features/              Large Files, Disk Map (treemap), Duplicates, Apps, Guide.
  Support/               Sizes (real allocation, no double counting), processes, open files, disk.
Sources/Tidy/            SwiftUI app: window, menu bar, scheduler, notifications, views.
Tests/TidyCoreTests/     PathValidator, scan and clean in a fake home, policy, duplicates, treemap.
Scripts/                 build.sh, test.sh
Resources/Info.plist
```

## How the safety rules are enforced

| Rule | Where |
|---|---|
| 1. Allowlist only | `PathValidator.checkAllowlist`, `RuleCatalog.allowlist` |
| 2. Locked: source, `.git`, `.env*`, keys, `~/.ssh`, Keychain, system | `PathValidator.checkLocked` |
| 3. Personal folders closed, except named cache paths (CapCut Cache, never Projects) | `AllowedRoot.allowsPersonalFolder`, `forbiddenComponents` |
| 4. Large Files and Duplicates: Trash only, hand-picked, never inside packages | `Cleaner.trash`, `.userPicked` context |
| 5. Re-validate right before delete (symlinks, `..`, case, identity) | `Cleaner` → `PathValidator.validate(…, expectedIdentity:)` |
| 6. Skip open files and running apps | `ProcessInspector`, `OpenFilesSnapshot`, rule `owners` |
| 7. Never download iCloud files | `FileSizer.isCloudOnly` (dataless flag) |
| 8. Real allocated size, hard links and clones counted once | `FileSizer.Ledger` |
| 9. No sudo, no network | No network code. Admin-only cleanups are in the Guide. |
| 10. History log, never deleted | `HistoryStore`, `PathViolation.historyLog` |

Safe items are deleted permanently. Review items go to the Trash. The automatic clean only removes Safe items. "Actually freed" and "Moved to Trash" are shown separately everywhere.

## Defaults chosen in the code

- The auto clean runs weekly, or when free space is below 30 GB. Low-space runs wait at least 6 hours between them.
- The scheduler runs inside the app every ~30 minutes. The menu bar item keeps Tidy running after the window closes. "Open Tidy at login" is in Settings and in Apps → Login Items.
- Age thresholds:
  - Logs: 1 day.
  - Crash reports: 7 days.
  - Installers in Downloads: 7 days.
  - `node_modules`: the project is untouched for 30 days.
  - Developer temp files: 1 hour, and the owning tool must not be running.
- `~/Library/Caches` subfolders over 1 GB, or with download-style names, are Review.
- Emptying the Trash is a Review item that is removed permanently.
- The bundle ID is the placeholder `local.tidy.Tidy`.

## Moved to the Guide instead of cleaned

- **Old simulator runtimes and GarageBand/Logic sound libraries.** Removing them needs an administrator password, which Tidy never asks for. Unavailable simulator *devices* are still cleaned.
- **Claude Code / git worktrees.** They contain `.git`, which is Locked everywhere.
- **Final Cut renders inside a library.** The inside of a library is Locked. External `.fcpcache` bundles are Review.

## Things to check first when it doesn't compile

These are the APIs I couldn't verify against the macOS 26 SDK:

- `.glassEffect(.regular, in: .rect(cornerRadius:))` in `Components.swift` (SelectionBar). Adjust it to the SDK's exact signature, or swap in `.background(.regularMaterial)`.
- The libproc calls in `ProcessInspector.swift` (`proc_listallpids`, `proc_pidinfo`, `PROC_PIDLISTFDS`, `proc_pidfdinfo`). They come from `Darwin`. If a constant or struct isn't visible, add a tiny C shim or `import Darwin.libproc`.
- `confstr(_CS_DARWIN_USER_TEMP_DIR…)` in `TidyEnvironment.swift`.
- `.macOS("26.0")` in `Package.swift`. With an older SwiftPM, use `.macOS(.v26)` or the newest available.
- Swift 6 strict concurrency is relaxed with `swiftLanguageModes: [.v5]`. Expect some `Sendable` warnings, not errors.
- In `SmartScanView`, `matchedGeometryEffect` between the card grid and the detail header is cosmetic. Remove it if it misbehaves.

## Not included (by design)

RAM cleaner, "speed boost", antivirus, language-file trimming.
