#!/usr/bin/env bash
set -euo pipefail

readonly MAX_CLIP_BYTES=1500000
readonly MAX_POSTER_BYTES=150000
readonly SESSION_SCREENS=(workspace-split-touch workspace-split-touch-keyboard workspace-full-touch workspace-split
  approval-command-strip approval-command)
readonly PLAIN_SCREENS=(lobby workspace-commands privacy-lock mac-status-home free-up-space-home)
readonly STORE_SCREENS=(workspace-full-display workspace-split workspace-split-touch-keyboard workspace-full-touch
  workspace-tabletop approval-command display-focus-two workspace-gamepad workspace-pencil settings-privacy lobby-home)
readonly CLIPS=(wide-light wide-dark narrow-light narrow-dark)

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
OUT="$REPO_ROOT/.build/release-media"
SCREENS="$OUT/screens"
WEBSITE="$REPO_ROOT/apps/website"
MUST_CAPTURE=1
MUST_INSTALL=0
MUST_MAKE_STORE=0

fail() {
  echo "error: $*" >&2
  exit 1
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --install) MUST_INSTALL=1 ;;
    --store) MUST_MAKE_STORE=1 ;;
    --screens)
      [ "$#" -ge 2 ] || fail "--screens needs a folder"
      SCREENS=$2
      MUST_CAPTURE=0
      shift
      ;;
    *)
      echo "usage: $0 [--screens <folder>] [--store] [--install]" >&2
      exit 2
      ;;
  esac
  shift
done

for tool in ffmpeg ffprobe cwebp jq; do
  command -v "$tool" >/dev/null || fail "$tool is not on PATH"
done
mkdir -p "$OUT"

if [ "$MUST_CAPTURE" -eq 1 ]; then
  names=("${PLAIN_SCREENS[@]}")
  for screen in "${SESSION_SCREENS[@]}"; do
    names+=("$screen@black" "$screen@white")
  done
  if [ "$MUST_MAKE_STORE" -eq 1 ]; then
    [ -n "${VETRO_DUO_SIMULATOR:-}" ] || fail "set VETRO_DUO_SIMULATOR to the id of an open iPhone Duo simulator"
    names+=("${STORE_SCREENS[@]}")
  fi
  VETRO_RELEASE_PARTS_ONLY=1 VETRO_SCREENS_ROOT="$SCREENS" VETRO_IPAD_TYPE_NAME="iPad Pro 11-inch (M5)" VETRO_IPAD_TURNED=1 \
    "$SCRIPT_DIR/export-screens.sh" client "${names[@]}"
fi

sample="$REPO_ROOT/apps/ClientApple/Sample"
interface="$REPO_ROOT/apps/ClientApple/UI"
xcrun swiftc -O -swift-version 6 -warnings-as-errors -D DEBUG -o "$OUT/release-media" \
  "$SCRIPT_DIR"/release-media/*.swift "$sample/SampleDesktop.swift" "$sample/SampleWords.swift" "$sample/DesktopCanvas.swift" \
  "$interface/TrackpadDotField.swift" "$interface/TrackpadDotField+Simulation.swift"

rm -f "$OUT"/gallery-*.png "$OUT/thumbnail.png" "$OUT/social-card.png" "$OUT"/clip-*
"$OUT/release-media" "$SCREENS" "$OUT" stills
sips -z 240 240 "$WEBSITE/public/icons/icon-512.png" --out "$OUT/thumbnail.png" >/dev/null
[ -s "$OUT/thumbnail.png" ] || fail "sips made no small picture"
if [ "$MUST_MAKE_STORE" -eq 1 ]; then
  rm -rf "$OUT/store"
  for texts in "$SCRIPT_DIR"/release-media/store-texts/*.json; do
    "$OUT/release-media" "$SCREENS" "$OUT" "$texts"
  done
fi
printf '%s\n' "${CLIPS[@]}" | xargs -P 2 -I '{}' "$OUT/release-media" "$SCREENS" "$OUT" '{}'

for clip in "${CLIPS[@]}"; do
  movie="$OUT/clip-$clip.mp4"
  poster="$OUT/clip-$clip.webp"
  cwebp -quiet -q 82 "$OUT/clip-$clip.png" -o "$poster"
  [ "$(stat -f %z "$movie")" -lt "$MAX_CLIP_BYTES" ] || fail "$movie is not below $MAX_CLIP_BYTES bytes"
  [ "$(stat -f %z "$poster")" -lt "$MAX_POSTER_BYTES" ] || fail "$poster is not below $MAX_POSTER_BYTES bytes"
  ffprobe -v error -show_entries stream=codec_type:format=duration -of json "$movie" \
    | jq -e '([.streams[].codec_type] == ["video"]) and (.format.duration | tonumber | . >= 15 and . <= 20)' >/dev/null \
    || fail "$movie must have one video, no sound, and 15 to 20 seconds"
done

if [ "$MUST_INSTALL" -eq 1 ]; then
  mkdir -p "$WEBSITE/public/clips"
  for clip in "${CLIPS[@]}"; do
    cp "$OUT/clip-$clip.mp4" "$OUT/clip-$clip.webp" "$WEBSITE/public/clips/"
  done
  cp "$OUT/social-card.png" "$WEBSITE/assets/social-card.png"
fi
ls -l "$OUT"/gallery-*.png "$OUT/thumbnail.png" "$OUT/social-card.png" "$OUT"/clip-*.mp4 "$OUT"/clip-*.webp
