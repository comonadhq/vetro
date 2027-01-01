#!/bin/sh
# usage: make-image.sh <app> <notices> <volume name> <output.dmg>
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
APP="$1"
NOTICES="$2"
VOLUME="$3"
OUTPUT="$4"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/vetro-image.XXXXXX")
MOUNT="$WORK/mount"

detach() {
  for _ in 1 2 3 4 5; do
    hdiutil detach "$MOUNT" -quiet 2>/dev/null && return 0
    sleep 1
  done
  hdiutil detach "$MOUNT" -force -quiet
}
cleanup() {
  if [ -d "$MOUNT/.background" ]; then
    detach || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

SIZE_MB=$(($(du -sm "$APP" | cut -f1) * 12 / 10 + 40))
diskutil image create blank --format RAW --size "${SIZE_MB}m" --volumeName "$VOLUME" "$WORK/draft.dmg" >/dev/null
mkdir "$MOUNT"
hdiutil attach "$WORK/draft.dmg" -nobrowse -mountpoint "$MOUNT" -quiet
mkdir "$MOUNT/.background"
cp "$HERE/background.png" "$MOUNT/.background/background.png"
ditto "$APP" "$MOUNT/$(basename "$APP")"
cp "$NOTICES" "$MOUNT/THIRD-PARTY-NOTICES.txt"
ln -s /Applications "$MOUNT/Applications"
/usr/bin/python3 "$HERE/layout.py" --folder "$MOUNT" --volume "$VOLUME" --app "$(basename "$APP")"
detach
rm -f "$OUTPUT"
diskutil image create from --format UDZO "$WORK/draft.dmg" "$OUTPUT"
