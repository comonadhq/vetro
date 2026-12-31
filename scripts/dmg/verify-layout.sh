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
/usr/bin/python3 - "$MOUNT" <<'PY'
import os
import plistlib
import struct
import sys

mount = sys.argv[1]
data = open(os.path.join(mount, ".DS_Store"), "rb").read()
assert data[:8] == b"\0\0\0\1Bud1", "the layout file has a wrong start"


def lists():
    at = data.find(b"bplist00")
    while at >= 0:
        size = struct.unpack(">I", data[at - 4:at])[0]
        yield plistlib.loads(data[at:at + size])
        at = data.find(b"bplist00", at + size)


def place(name):
    head = struct.pack(">I", len(name)) + name.encode("utf-16-be") + b"Ilocblob" + struct.pack(">I", 16)
    assert data.count(head) == 1, f"the layout has no place for {name}"
    at = data.index(head) + len(head)
    return struct.unpack(">II", data[at:at + 8])


found = {key: value for entry in lists() for key, value in entry.items()}
width, height = 640, 400
assert found["WindowBounds"].endswith("{640, 400}}"), found["WindowBounds"]
assert found["backgroundType"] == 2 and b"/.background/background.png" in found["backgroundImageAlias"]
app = next(name for name in os.listdir(mount) if name.endswith(".app"))
left, right, notices = place(app), place("Applications"), place("THIRD-PARTY-NOTICES.txt")
assert left[0] < width / 2 < right[0] < width and left[1] == right[1] < height, (left, right)
assert notices[1] > height, "the notices are in the visible part"
visible = {name for name in os.listdir(mount) if not name.startswith(".")}
assert visible == {app, "Applications", "THIRD-PARTY-NOTICES.txt"}, visible
PY
echo "The disk image has its layout."
