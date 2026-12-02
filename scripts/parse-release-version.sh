#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <vMAJOR.MINOR.PATCH[-(alpha|beta|rc).N]>" >&2
  exit 1
fi

TAG="$1"

python3 - "$TAG" <<'PY'
import re
import sys

tag = sys.argv[1]
pattern = re.compile(
    r"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(alpha|beta|rc)\.([1-9][0-9]*))?$"
)
match = pattern.fullmatch(tag)
if not match:
    sys.stderr.write(f"Invalid release tag '{tag}'. Expected vMAJOR.MINOR.PATCH[-(alpha|beta|rc).N]\n")
    sys.exit(1)

major = int(match.group(1))
minor = int(match.group(2))
patch = int(match.group(3))
stage = match.group(4)
pre_num = int(match.group(5)) if match.group(5) is not None else None

if major > 99 or minor > 99 or patch > 99:
    sys.stderr.write(f"Version component out of supported bounds (0..99) in '{tag}'\n")
    sys.exit(1)

if stage is not None:
    if pre_num is None or pre_num < 1 or pre_num > 99:
        sys.stderr.write(f"Prerelease number out of supported bounds (1..99) in '{tag}'\n")
        sys.exit(1)
    stage_base = {"alpha": 100, "beta": 200, "rc": 500}[stage]
    stage_offset = stage_base + pre_num
    is_prerelease = "true"
    channel = "beta"
else:
    stage_offset = 999
    is_prerelease = "false"
    channel = "stable"

build_number = major * 10_000_000 + minor * 100_000 + patch * 1_000 + stage_offset
if build_number <= 1:
    sys.stderr.write(f"Computed build number {build_number} must exceed 1\n")
    sys.exit(1)

version = tag[1:]
print(f"TAG={tag}")
print(f"VERSION={version}")
print(f"BUILD_NUMBER={build_number}")
print(f"IS_PRERELEASE={is_prerelease}")
print(f"CHANNEL={channel}")
PY
