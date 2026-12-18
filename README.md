# Tidy 0.2

A safe, native cleaner for macOS 26 (Apple silicon). It's built with Swift, SwiftUI and Swift Concurrency, and it has no third-party dependencies.

> **Status: unbuilt and untested.** Version 0.2 was written on top of your 0.1 code in an environment without a macOS SDK or a Swift compiler, so it has never been compiled or run. Expect a round of small compile errors on the first build (see *Things to check first* below). Fix them in Claude Code, run the tests, then try a practice run before a real clean.

---

## বাংলায় সংক্ষেপে: ০.২-এ কী বদলাল

- **কিছুই নিজে থেকে মোছে না।** আগের "Automatic clean" পুরো বাদ। এখন শুধু রিমাইন্ডার (নোটিফিকেশন), সেটাও আপনি Settings থেকে চালু করলে। প্রতিটা ক্লিনের আগে একটা শিট দেখায়: কী মুছবে, কী Trash-এ যাবে, কোন Review আইটেম আপনি বেছেছেন। আপনি "Clean Now" চাপলে তবেই কাজ শুরু।
- **অনেক গভীর স্ক্যান।** নতুন ক্যাটাগরি: App Store অ্যাপের ক্যাশ, Electron অ্যাপের ক্যাশ (Notion, Slack, VS Code ইত্যাদি), মুছে ফেলা অ্যাপের অবশিষ্ট ফাইল, iPhone/iPad ব্যাকআপ ও আপডেট ফাইল, Mail-এর ডাউনলোড, পুরনো প্রজেক্টের node_modules/vendor/build ফোল্ডার, আর অনেক ডেভেলপার টুলের ক্যাশ।
- **Storage Audit (নতুন পাতা):** ~/Library আর লুকানো ফোল্ডারে কোন অ্যাপ কত জায়গা নিচ্ছে দেখায়। এটা শুধু দেখে, কিছু মোছে না।
- **চালু অ্যাপের ক্যাশ:** কোন অ্যাপ খোলা থাকায় কত জায়গা বাদ পড়ল দেখায়, আর "Quit…" বাটন দেয়। আপনি হ্যাঁ বললে তবেই অ্যাপ বন্ধ করতে বলে।
- **সার্চ আর সর্ট**, Practice mode (আগের Dry run) এক ক্লিকে বন্ধ করার বাটন, আর "Always move to the Trash" অপশন।
- বিল্ড: `bash Scripts/test.sh` তারপর `bash Scripts/build.sh`। আগের মতোই।

---

## What changed in 0.2

**Nothing happens on its own.** The 0.1 scheduler cleaned Safe items automatically. That is gone.

- `AutoCleaner` and `AutoCleanPolicy` are removed. The scheduler (`Scheduler.swift`) now only posts a reminder notification, and only when you turn reminders on (off by default). It never scans or deletes.
- `Cleaner` refuses any item with the old `.scheduled` origin ("Tidy never cleans automatically").
- Every clean goes through a confirmation sheet that lists what is deleted for good, what goes to the Trash, and each Review item you ticked. Review items are never pre-ticked.
- Quitting an app is only offered ("Quit…"), behind a confirmation dialog. Tidy asks the app to quit normally, so it can ask you to save.
- The validator for each item is built from **that item's own rule** (before, it used every rule's folders at once).
- Old settings files load as before. Old automatic-clean keys are ignored. New categories are switched on for people upgrading from 0.1; categories you turned off stay off.

**Why 0.1 found so little:**
1. Caches of any running app were skipped, with no hint why. Now the scan shows how much was skipped and which app holds it.
2. `~/Library/Caches` was read only at the top level, and many places were never looked at: app sandbox containers, Electron app caches, leftovers of removed apps, device backups, project build folders, many developer tools.
3. Mail, Safari and app containers need Full Disk Access. The scan lists what it couldn't read.

## What's new

| Area | What it does | Tier |
|---|---|---|
| App Store app caches | `~/Library/Containers/*/Data/Library/Caches/*` and Group Containers. Apple's own skipped. | Safe (Review over 1 GB) |
| Electron app caches | `Cache`, `Code Cache`, `GPUCache` and similar in Application Support, only next to a real Chromium profile. | Safe |
| Leftovers of removed apps | Support files, caches, containers and settings of apps that are no longer installed (also checked with Launch Services). Not used for 30 days. | Review, Trash |
| iPhone & iPad | Device backups (named by device and date) and downloaded `.ipsw` updates. | Review / Safe |
| Project build files | `node_modules`, `vendor`, `target`, `Pods`, `.build`, `.next`, `.venv` and more, only next to their project file, only in projects untouched for 30 days. A `vendor`/`build`/`Pods`/`target` folder inside a git repo is only listed when `.gitignore` names it (so a WordPress plugin's committed vendor folder is safe). | Review, Trash |
| Mail | Mail Downloads older than 7 days. | Safe |
| Developer tools | `~/.cache`, Cargo, Maven, Composer, WP-CLI, Conda, Dart pub, Bun, Cypress, node-gyp, Gradle wrappers, Android Studio, JetBrains, old VS Code workspace storage. | Safe / Review |
| System junk | Old files in your temp and per-user cache folders, more installer types (`.xip`, `.ipsw`, `.apk`, `.aab`). | Review |
| Storage Audit | New sidebar page. Lists app data in ~/Library and hidden home folders with its owner: installed app, removed app, Apple, developer tool. Read-only. | Never deletes |
| Smart Scan | Search and sort inside a category, one-line description per category, "in use" summary with a Quit… offer. | — |
| Settings | Practice mode (dry run), Always move to the Trash, project folders, reminders (never clean). | — |
| Guide | New entries: why Tidy never trims app language files; local AI models (measured only). | — |

Practice mode (the old Dry run) is **off by default for new installs**; your saved choice is kept. Every clean still needs your confirmation. If you want it on by default, change `dryRun` in `TidySettings` to `true`.

## Things to check first in 0.2

1. Build errors in the new files: `DeepRules.swift`, `StorageAudit.swift`, `StorageAuditView.swift`, and the edits in `SmartScanView.swift`, `SettingsView.swift`, `AppModel.swift`.
2. `LSCopyApplicationURLsForBundleIdentifier` in `AppInventory.swift` (CoreServices). If it doesn't resolve, return `false` from `launchServicesKnows`; leftovers then rely on the Applications folders only.
3. Run `bash Scripts/test.sh`. New tests: `DeepRulesTests.swift`, `ReminderPolicyTests`, the always-Trash test, and the test that a `.scheduled` origin removes nothing.
4. Open Storage Audit first: it only reads, so it's the safest way to see what the new rules will find.
5. Then turn Practice mode on in Settings and run Smart Scan once. Check Leftovers and Project Build Files carefully before a real clean.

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

## 7. Practice mode first (recommended)

Turn on **Settings → Safety → Practice mode (dry run)**. Smart Scan, Large Files, Duplicates and Apps then check every item and record what they *would* remove, but delete nothing. History shows these runs with a "Practice run" badge. When it looks right, turn it off from the banner or Settings.

---

## What's where

```
Sources/TidyCore/        UI-free engine. Every scan, size, safety and delete decision.
  Engine/PathValidator   The single gate every delete passes (safety rules 1-5).
  Engine/ScanEngine      Runs the rules and builds the scan report.
  Engine/Cleaner         The only code that removes files. Re-validates right before each one.
  Engine/HistoryStore    ~/Library/Logs/Tidy/history.json (never deleted, restore from Trash).
  Engine/Settings        Settings, plus the reminder policy (notification only, never cleans).
  Rules/                 One rule per junk type. Add a rule without touching the engine.
  Features/              Large Files, Disk Map (treemap), Duplicates, Apps, Storage Audit, Guide.
  Support/               Sizes (real allocation, no double counting), processes, open files, disk.
Sources/Tidy/            SwiftUI app: window, menu bar, reminders, notifications, views.
Tests/TidyCoreTests/     PathValidator, scan and clean in a fake home, deep rules, reminders, duplicates, treemap.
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

Safe items are deleted permanently (or moved to the Trash with "Always move to the Trash"). Review items go to the Trash. Nothing is removed without your confirmation. "Actually freed" and "Moved to Trash" are shown separately everywhere.

## Defaults chosen in the code

- Reminders are off by default. When on: every 7 days, or when free space is below 30 GB (at most once a day). A reminder is only a notification.
- The reminder check runs inside the app every ~30 minutes. The menu bar item keeps Tidy running after the window closes. "Open Tidy at login" is in Settings and in Apps → Login Items.
- Age thresholds:
  - Logs: 1 day.
  - Crash reports: 7 days.
  - Installers in Downloads: 7 days.
  - Project build folders: the project is untouched for 30 days.
  - Leftovers of removed apps: not used for 30 days.
  - Old temp files: 3 days; old per-user cache files: 7 days.
  - Developer temp files: 1 hour, and the owning tool must not be running.
- `~/Library/Caches` subfolders over 1 GB, or with download-style names, are Review.
- Emptying the Trash is a Review item that is removed permanently.
- The bundle ID is the placeholder `local.tidy.Tidy`.

## Moved to the Guide instead of cleaned

- **Old simulator runtimes and GarageBand/Logic sound libraries.** Removing them needs an administrator password, which Tidy never asks for. Unavailable simulator *devices* are still cleaned.
- **Claude Code / git worktrees.** They contain `.git`, which is Locked everywhere.
- **Final Cut renders inside a library.** The inside of a library is Locked. External `.fcpcache` bundles are Review.

## Things to check first when it doesn't compile (from 0.1, still true)

These are the APIs that couldn't be verified against the macOS 26 SDK:

- `.glassEffect(.regular, in: .rect(cornerRadius:))` in `Components.swift` (SelectionBar). Adjust it to the SDK's exact signature, or swap in `.background(.regularMaterial)`.
- The libproc calls in `ProcessInspector.swift` (`proc_listallpids`, `proc_pidinfo`, `PROC_PIDLISTFDS`, `proc_pidfdinfo`). They come from `Darwin`. If a constant or struct isn't visible, add a tiny C shim or `import Darwin.libproc`.
- `confstr(_CS_DARWIN_USER_TEMP_DIR…)` in `TidyEnvironment.swift`.
- `.macOS("26.0")` in `Package.swift`. With an older SwiftPM, use `.macOS(.v26)` or the newest available.
- Swift 6 strict concurrency is relaxed with `swiftLanguageModes: [.v5]`. Expect some `Sendable` warnings, not errors.
- In `SmartScanView`, `matchedGeometryEffect` between the card grid and the detail header is cosmetic. Remove it if it misbehaves.

## Not included (by design)

RAM cleaner, "speed boost", antivirus, language-file trimming (it breaks app signatures), any automatic or scheduled clean.
