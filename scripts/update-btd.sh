#!/bin/bash
# Copies btd's screen time recorder into Vendor/btd, so Isle builds and records
# without a btd checkout. Run it after the recorder changes in btd.
#
#   scripts/update-btd.sh [path to a btd checkout]   (default ../btd)
#
# Copies BtdKit's sources and tests (app/BtdKit/Sources/BtdKit, app/BtdKit/Tests and its
# Package.resolved) and the four recorder files from app/Mac/Sources, so
# `swift test --package-path Vendor/btd/BtdKit` runs btd's own tests (the calendar feed,
# work items, screen time) on Isle's copy. btd is GPLv3; its license comes along.
set -euo pipefail
cd "$(dirname "$0")/.."
BTD="${1:-../btd}"
[ -d "$BTD/app/BtdKit/Sources/BtdKit" ] || { echo "No btd checkout at $BTD"; exit 1; }
OUT=Vendor/btd
rm -rf "$OUT/BtdKit/Sources" "$OUT/BtdKit/Tests" "$OUT/Recorder"
mkdir -p "$OUT/BtdKit/Sources" "$OUT/Recorder"
cp -R "$BTD/app/BtdKit/Sources/BtdKit" "$OUT/BtdKit/Sources/BtdKit"
cp -R "$BTD/app/BtdKit/Tests" "$OUT/BtdKit/Tests"
cp "$BTD/app/BtdKit/Package.resolved" "$OUT/BtdKit/Package.resolved"
for file in FocusTracker ScreenTimeModel RecorderPermissions ScreenTimePreview; do
  cp "$BTD/app/Mac/Sources/$file.swift" "$OUT/Recorder/$file.swift"
done
cp "$BTD/LICENSE" "$OUT/LICENSE"
git -C "$BTD" rev-parse HEAD > "$OUT/UPSTREAM_COMMIT" 2>/dev/null || echo unknown > "$OUT/UPSTREAM_COMMIT"
if [ -n "$(git -C "$BTD" status --porcelain -- app/BtdKit/Sources app/BtdKit/Tests app/Mac/Sources 2>/dev/null)" ]; then
  echo "+ uncommitted changes" >> "$OUT/UPSTREAM_COMMIT"
fi
echo "Copied btd $(head -1 "$OUT/UPSTREAM_COMMIT") into $OUT"
