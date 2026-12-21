#!/bin/bash
# Builds Tidy.app for Apple silicon.
#   Scripts/build.sh            release build into build/Tidy.app
#   Scripts/build.sh debug      debug build
# Signs with the "Tidy Local Signing" certificate if it is in your keychain
# (see README), otherwise ad-hoc.
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
IDENTITY="${TIDY_SIGNING_IDENTITY:-Tidy Local Signing}"
APP="build/Tidy.app"

echo "==> swift build ($CONFIG, arm64)"
swift build -c "$CONFIG" --arch arm64 --product Tidy
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Tidy" "$APP/Contents/MacOS/Tidy"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --deep --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
    echo "    Signed with \"$IDENTITY\". Full Disk Access stays granted after rebuilds."
else
    codesign --force --deep --sign - "$APP"
    echo "    No \"$IDENTITY\" certificate found, so the app is signed ad-hoc."
    echo "    Ad-hoc apps lose Full Disk Access after every rebuild. See README, step 3."
fi
codesign --verify --verbose=1 "$APP" || true

echo
echo "Done: $(pwd)/$APP"
echo "Copy it to /Applications before granting Full Disk Access:"
echo "    ditto \"$APP\" /Applications/Tidy.app"
