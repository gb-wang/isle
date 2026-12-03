#!/bin/bash
# Xcode build phase: copies the MediaRemote adapter into the app's Resources
# and signs it with the app's identity. Run scripts/build-adapter.sh first
# (build.sh does).
set -euo pipefail

SRC="$SRCROOT/Vendor/build/MediaRemoteAdapter.framework"
SCRIPT="$SRCROOT/Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl"
DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/MediaRemoteAdapter"

if [ ! -d "$SRC" ]; then
  echo "error: $SRC is missing. Run scripts/build-adapter.sh (needs CMake)."
  exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST"
cp -R "$SRC" "$DEST/"
cp "$SCRIPT" "$DEST/"

if [ "${CODE_SIGNING_ALLOWED:-YES}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$DEST/MediaRemoteAdapter.framework"
fi
