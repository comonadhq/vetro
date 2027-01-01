#!/bin/sh
# [control:host-dmg-layout]
# usage: verify-layout.sh [mounted image]   With no argument, it makes a small image and checks that one.
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MOUNT="${1:-}"
if [ -z "$MOUNT" ]; then
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/vetro-layout.XXXXXX")
  MOUNT="$WORK/mount"
  trap 'hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT
  mkdir -p "$WORK/Vetro for Mac.app/Contents" "$MOUNT"
  printf 'notices' > "$WORK/Vetro for Mac.app/Contents/notices"
  "$HERE/make-image.sh" "$WORK/Vetro for Mac.app" "$WORK/Vetro for Mac.app/Contents/notices" "Vetro Layout Check" "$WORK/check.dmg" >/dev/null
  hdiutil attach "$WORK/check.dmg" -nobrowse -readonly -mountpoint "$MOUNT" -quiet
fi

test -L "$MOUNT/Applications"
cmp -s "$HERE/background.png" "$MOUNT/.background/background.png"
/usr/bin/python3 "$HERE/check_layout.py" "$MOUNT"
echo "The disk image has its layout."
