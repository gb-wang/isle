#!/bin/bash
# Builds Isle, a Dynamic Island for the MacBook notch.
#
#   bash build.sh             build ./build/Isle.app (Release)
#   bash build.sh --install   build, then install to /Applications and launch it
#                             (quits the running copy first)
#   bash build.sh --dev       build Debug (debug commands via scripts/islectl.sh)
#                             and install it over /Applications/Isle.app: same
#                             name, bundle id and signature, so the permissions
#                             and settings macOS gave Isle carry over
#
# Needs Xcode, XcodeGen and CMake (brew install xcodegen cmake).
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
HERE="$(pwd)"
MODE="${1:-}"

APP_NAME="Isle"
BUNDLE_ID="com.gbwang.isle"
CONFIG="Release"
if [ "$MODE" = "--dev" ]; then
  CONFIG="Debug"
fi

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen"; exit 1; }

bash scripts/build-adapter.sh
xcodegen generate --quiet

# Sign with an Apple Development certificate when there is one: macOS ties
# Accessibility access to the signature, and a stable one keeps it across builds.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ {print $2; exit}')"
IDENTITY="${IDENTITY:--}"

echo "Building $APP_NAME.app ($CONFIG)..."
xcodebuild -project Isle.xcodeproj -scheme Isle -configuration "$CONFIG" \
  -derivedDataPath build/DerivedData -quiet \
  ISLE_PRODUCT_NAME="$APP_NAME" ISLE_BUNDLE_ID="$BUNDLE_ID" ISLE_SIGN_IDENTITY="$IDENTITY" build

mkdir -p build
rm -rf "build/$APP_NAME.app"
cp -R "build/DerivedData/Build/Products/$CONFIG/$APP_NAME.app" build/
APP="$HERE/build/$APP_NAME.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Keep Launch Services from sending isle:// links to the copy Xcode built.
"$LSREGISTER" -u "$HERE/build/DerivedData/Build/Products/$CONFIG/$APP_NAME.app" >/dev/null 2>&1 || true
echo "Built $APP"

is_running() { pgrep -f "$1.app/Contents/MacOS/" >/dev/null 2>&1; }

if [ "$MODE" = "--install" ] || [ "$MODE" = "--dev" ]; then
  DEST="/Applications/$APP_NAME.app"
  if [ -d "$DEST" ]; then
    EXISTING="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$DEST/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$EXISTING" != "$BUNDLE_ID" ]; then
      echo "$DEST belongs to another app ($EXISTING); not replacing it."
      exit 1
    fi
  fi
  if is_running "$APP_NAME"; then
    echo "Quitting the running copy..."
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 40); do is_running "$APP_NAME" || break; sleep 0.25; done
  fi
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
  "$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
  open "$DEST"
  echo "Installed and launched $DEST"
fi
