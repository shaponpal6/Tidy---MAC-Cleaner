# Release checklist

Needs you (cannot be done by the code):
- [ ] Apple Developer Program membership ($99/yr) → "Developer ID Application" certificate in Keychain.
- [ ] `xcrun notarytool store-credentials "tidy-notary" ...` once.
- [ ] **Icon:** remove the Apple logo from the artwork (trademark), regenerate `Resources/AppIcon.icns`.
- [ ] **Name:** check "Tidy" for trademark conflicts (app stores, USPTO/WIPO) and change the bundle id `local.tidy.Tidy` to your own reverse-domain id.
- [ ] Install Xcode; run `bash Scripts/test.sh`; write tests for the new engines (Explorer validator, AdminValidator/AdminScript, AlertPolicy, license).
- [ ] Decide the trial rule (see below) and where payments/keys are sold (Paddle, Lemon Squeezy, Gumroad).
- [ ] Terms/EULA text, support email, website.

Licensing (built, not yet enforced):
- Keys are Ed25519-signed. Private key: `~/.tidy-license/private.key` (back it up; never commit it). Public key is in `LicenseStore.publicKeyBase64`.
- Make a key: `swift run tidy-license issue ~/.tidy-license/private.key "Name" email@example.com [days]`
- Rule: 14-day trial; after it, scanning is free and every removal is locked (`CleanGate`, checked inside `Cleaner` and the admin/dev-tool runners). Practice mode and Restore stay free. To test the lock on your own Mac, delete nothing: set `trial-start.txt` in `~/Library/Application Support/Tidy` to a date 15+ days ago (and remove license.txt).

Release:
1. Bump `CFBundleShortVersionString` / `CFBundleVersion` in `Resources/Info.plist`.
2. `TIDY_DEVELOPER_ID="Developer ID Application: …" TIDY_NOTARY_PROFILE=tidy-notary bash Scripts/release.sh`
3. Upload `build/Tidy-<version>.dmg`.
4. Later: automatic updates (Sparkle) once the above works.
