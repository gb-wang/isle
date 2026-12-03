#!/bin/bash
# Runs Isle's tests, all on synthetic data.
#
#   bash scripts/test.sh        btd's BtdKit tests on Isle's copy, then IsleTests (the
#                               calendar's rules, with btd's web calendar cases)
#   bash scripts/test.sh --ui   also IsleUITests: opens the notch's calendar on a synthetic
#                               week and clicks through it. Quits Isle while they run (its
#                               notch sits where the tests click) and opens it again after.
#                               macOS asks for your password once to turn on Automation Mode.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
UI=0
[ "${1:-}" = "--ui" ] && UI=1

echo "BtdKit (btd's own tests)..."
[ "${SKIP_BTDKIT:-0}" = 1 ] || swift test --package-path Vendor/btd/BtdKit --disable-sandbox

bash scripts/build-adapter.sh
xcodegen generate --quiet
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ {print $2; exit}')"
IDENTITY="${IDENTITY:--}"

ONLY=(-only-testing:IsleTests)
RESTART=0
if [ "$UI" = 1 ]; then
  ONLY+=(-only-testing:IsleUITests)
  if pgrep -f "/Isle.app/Contents/MacOS/Isle" >/dev/null 2>&1; then
    RESTART=1
    osascript -e 'tell application id "com.gbwang.isle" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 1 40); do pgrep -f "/Isle.app/Contents/MacOS/Isle" >/dev/null 2>&1 || break; sleep 0.25; done
  fi
  # Isle Dev, if it's running, sits in the same place.
  osascript -e 'tell application id "com.gbwang.isle.dev" to quit' >/dev/null 2>&1 || true
fi

mkdir -p build
LOG="build/tests.log"
echo "Isle's tests (log: $LOG)..."
# The Dev build's name and bundle id, so the tests never touch Isle's own settings.
set +e
xcodebuild test -project Isle.xcodeproj -scheme Isle -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  ISLE_PRODUCT_NAME="Isle Dev" ISLE_BUNDLE_ID=com.gbwang.isle.dev ISLE_SIGN_IDENTITY="$IDENTITY" \
  "${ONLY[@]}" >"$LOG" 2>&1
STATUS=$?
set -e
grep -E "error:|Test Suite .*(passed|failed)|Test Case .*failed|[✔✘] |Executed|\*\* TEST" "$LOG" | grep -v "^ld: warning" || true

[ "$RESTART" = 1 ] && open -b com.gbwang.isle
exit "$STATUS"
