#!/bin/sh
set -eu

APP="${1:?path of the app}"
SECONDS_TO_RUN="${2:-5}"

case "$(cd "$APP" && pwd -P)" in
  /Applications/*)
    echo "Refused to start an installed app: $APP" >&2
    exit 1
    ;;
esac
EXECUTABLE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")"

"$EXECUTABLE" >/dev/null 2>&1 &
APP_PID=$!
trap 'kill "$APP_PID" 2>/dev/null || true' EXIT
SECOND=0
while [ "$SECOND" -lt "$SECONDS_TO_RUN" ]; do
  sleep 1
  SECOND=$((SECOND + 1))
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    STATUS=0
    wait "$APP_PID" || STATUS=$?
    echo "The app stopped with exit $STATUS in less than $SECONDS_TO_RUN seconds" >&2
    exit 1
  fi
done
kill "$APP_PID"
wait "$APP_PID" 2>/dev/null || true
trap - EXIT
echo "The app ran for $SECONDS_TO_RUN seconds"
