#!/bin/bash
# Sends a debug command to a running "Isle Dev" build (bash build.sh --dev).
#
#   scripts/islectl.sh open | close | volume | brightness | bt | bt-off |
#                      charging | low | tab-media | tab-devices | tab-batteries |
#                      tab-downloads | download | download-done | download-off |
#                      menus-long | menus-full | menus-real
set -euo pipefail
CMD="${1:?usage: islectl.sh COMMAND}"
case "$CMD" in
  *[!a-z-]*) echo "bad command: $CMD"; exit 1 ;;
esac
osascript -l JavaScript -e "
ObjC.import('Foundation');
\$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('com.gbwang.isle.debug', '$CMD', \$(), true);
" >/dev/null
