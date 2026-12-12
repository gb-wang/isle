#!/bin/bash
# Sends a debug command to a running Debug build of Isle (bash build.sh --dev).
#
#   scripts/islectl.sh open | close | volume | brightness | bt | bt-off |
#                      charging | low | tab-media | tab-devices | tab-batteries |
#                      tab-downloads | download | download-done | download-off |
#                      tab-calendar | tab-full-calendar | calendar-day | calendar-five |
#                      calendar-week | calendar-month | calendar-next | calendar-previous |
#                      calendar-today | menus-long | menus-full | menus-real |
#                      tab-timers | pomodoro | countdown | stopwatch | water |
#                      tab-mirror | tab-teleprompter | teleprompter-play
#
# Launch it with --preview-calendar for a synthetic week in the calendar:
#   open -a Isle --args --preview-calendar
set -euo pipefail
CMD="${1:?usage: islectl.sh COMMAND}"
case "$CMD" in
  *[!a-z-]*) echo "bad command: $CMD"; exit 1 ;;
esac
osascript -l JavaScript -e "
ObjC.import('Foundation');
\$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('com.gbwang.isle.debug', '$CMD', \$(), true);
" >/dev/null
