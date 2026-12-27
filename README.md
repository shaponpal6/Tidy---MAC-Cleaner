# Tidy 0.3

A cache cleaner for macOS 14 or later, built with Swift and SwiftUI, with no third-party dependencies.

**Tidy removes caches only.** It never lists or removes documents, projects, downloads, app settings or app data.

## বাংলায় সংক্ষেপে

- শুধু ক্যাশ খোঁজে। `Resources/cache-blueprint.json`-এ যেসব জায়গা লেখা আছে, শুধু সেখানেই দেখে।
- শেষ তালা `CacheGuard` কোডে লেখা: ক্যাশ/লগ জায়গার বাইরের কিছু কোনো নিয়মেই মোছা যায় না।
- নিজে থেকে কিছু মোছে না। বড় ডাউনলোড-জাতীয় ক্যাশ (Gradle, Xcode build) টিক দেওয়া থাকে না, আর Trash-এ যায়।

## How it decides what to look at

1. `Resources/cache-blueprint.json` lists where each app and tool keeps its cache.
2. An app's entry applies only when the app is installed. Other installed apps get `~/Library/Caches/<bundle id>` and their sandbox cache folder.
3. `Engine/CacheGuard.swift` checks every item again, in scan and in clean, whatever the blueprint says.

To support another app, add an entry to the blueprint. If its cache is outside the places `CacheGuard` allows, the guard must be changed in code too.

## 1. Requirements

- macOS 14 or later.
- Xcode 26 or later, with its command line tools selected (`xcode-select -p`).

## 2. Run the tests

```bash
cd Tidy
Scripts/test.sh
```

Every scan and delete test runs in a throwaway folder under the temp directory, never in your home folder. Two tests move fake cache files to the real Trash and then put them back.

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

Without this access, Tidy still works but can't measure Safari and some app containers. Those places are listed under "couldn't be read".

## 7. Practice mode first (recommended)

Turn on **Settings → Safety → Practice mode (dry run)**. Scan & Clean then checks every item and records what it *would* remove, but delete nothing. History shows these runs with a "Practice run" badge. When it looks right, turn it off from the banner or Settings.

## What's where

```
Sources/TidyCore/        UI-free engine.
  Rules/Blueprint        Reads the blueprint and finds installed apps.
  Engine/CacheGuard      The last lock: cache places only.
  Engine/PathValidator   Checks symlinks, "..", locked names and identity before a delete.
  Engine/Cleaner         The only code that removes files.
  Engine/HistoryStore    ~/Library/Logs/Tidy/history.json, with Put Back for the Trash.
Sources/Tidy/            SwiftUI app.
Tests/TidyCoreTests/     Blueprint and guard, scan and clean in a fake home, path safety.
Resources/               Info.plist, translations, cache-blueprint.json.
```

Safe items are deleted for good (or moved to the Trash with "Always move to the Trash"). "Check first" items go to the Trash. Items of a running app cannot be picked. Nothing is removed without your confirmation.
