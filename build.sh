#!/bin/bash
# Builds NotchPDF.app from the Swift files and installs it in /Applications.
# Usage:  bash build.sh
set -e
cd "$(dirname "$0")"

APP_NAME="NotchPDF"
OUT="build"
APP="$OUT/$APP_NAME.app"

# 1. Apple's free developer tools (compiler). Only needed once.
if ! xcode-select -p >/dev/null 2>&1; then
  echo ""
  echo "Apple's command line developer tools aren't installed yet."
  echo "A window is about to pop up. Click 'Install', wait until it finishes,"
  echo "then run this again:  bash build.sh"
  echo ""
  xcode-select --install || true
  exit 1
fi

# 2. Build
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null || true

ARCH="$(uname -m)"
echo "Building $APP_NAME for $ARCH ... (about a minute)"
if ! swiftc -O -swift-version 5 -target "$ARCH-apple-macos13.0" \
      Sources/*.swift -o "$APP/Contents/MacOS/$APP_NAME"; then
  echo ""
  echo "=================================================="
  echo " Build failed. Copy EVERYTHING above this line and"
  echo " open an issue on the GitHub page with it."
  echo "=================================================="
  exit 1
fi

# 3. Sign it so macOS lets it run (free "ad-hoc" signature, only for your Mac)
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

# 4. Install + launch
pkill -x "$APP_NAME" 2>/dev/null || true
# wait until the old copy has really quit (otherwise macOS can fail to open the new one)
for i in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
  sleep 0.5
done
DEST="/Applications/$APP_NAME.app"
rm -rf "$DEST" 2>/dev/null || true
if cp -R "$APP" "$DEST" 2>/dev/null; then
  echo "Installed to $DEST"
else
  mkdir -p "$HOME/Applications"
  DEST="$HOME/Applications/$APP_NAME.app"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  echo "Installed to $DEST"
fi

sleep 1
open "$DEST" || { sleep 2; open "$DEST"; } || true
echo ""
echo "Done! NotchPDF is running (look for the little icon in your menu bar)."
echo "Now drag any PDF toward the notch at the top of your screen."
