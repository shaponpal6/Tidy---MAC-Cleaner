#!/bin/bash
# Builds a distributable Tidy.dmg.
#
#   Scripts/release.sh --dmg-only     DMG without Apple notarization (no Apple account needed)
#                                     add TIDY_UNIVERSAL=1 so it also runs on Intel Macs
#   Scripts/release.sh                Developer ID sign + notarize + staple (needs the two variables below)
#
# Needs, for a real release:
#   TIDY_DEVELOPER_ID   e.g. "Developer ID Application: Your Name (TEAMID)"
#   TIDY_NOTARY_PROFILE a profile saved once with:
#       xcrun notarytool store-credentials "tidy-notary" --apple-id <id> --team-id <TEAMID>
set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
APP="build/Tidy.app"
DMG="build/Tidy-$VERSION.dmg"
STAGE="build/dmg-stage"

if [[ "$MODE" != "--dmg-only" ]]; then
    : "${TIDY_DEVELOPER_ID:?Set TIDY_DEVELOPER_ID to your Developer ID Application identity}"
    : "${TIDY_NOTARY_PROFILE:?Set TIDY_NOTARY_PROFILE (see the header of this script)}"
    TIDY_SIGNING_IDENTITY="$TIDY_DEVELOPER_ID" bash Scripts/build.sh release
    echo "==> Re-signing for distribution (hardened runtime, secure timestamp)"
    codesign --force --deep --options runtime --timestamp --sign "$TIDY_DEVELOPER_ID" "$APP"
    codesign --verify --strict --verbose=2 "$APP"
else
    bash Scripts/build.sh release
fi

echo "==> Making $DMG"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Tidy.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Tidy" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

if [[ "$MODE" == "--dmg-only" ]]; then
    echo "Done (not notarized): $DMG"
    shasum -a 256 "$DMG"
    exit 0
fi

codesign --force --timestamp --sign "$TIDY_DEVELOPER_ID" "$DMG"
echo "==> Notarizing (takes a few minutes)"
xcrun notarytool submit "$DMG" --keychain-profile "$TIDY_NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "Done: $DMG"
