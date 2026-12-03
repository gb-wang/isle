#!/bin/bash
# Builds MediaRemoteAdapter.framework from Vendor/mediaremote-adapter into
# Vendor/build. The app ships the framework and its Perl script in
# Contents/Resources/MediaRemoteAdapter; /usr/bin/perl loads them to read
# now-playing info, which macOS 15.4+ no longer gives to third-party apps.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SRC="Vendor/mediaremote-adapter"
WORK="Vendor/build/cmake"
OUT="Vendor/build/MediaRemoteAdapter.framework"

if [ -d "$OUT" ] && [ -z "$(find "$SRC" -newer "$OUT/MediaRemoteAdapter" -type f 2>/dev/null | head -1)" ]; then
  exit 0
fi

command -v cmake >/dev/null || { echo "Install CMake first: brew install cmake"; exit 1; }
echo "Building MediaRemoteAdapter.framework..."
cmake -S "$SRC" -B "$WORK" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$WORK" --target MediaRemoteAdapter >/dev/null
rm -rf "$OUT"
cp -R "$WORK/MediaRemoteAdapter.framework" "$OUT"
touch "$OUT/MediaRemoteAdapter"
