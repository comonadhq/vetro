#!/usr/bin/env bash
set -euo pipefail

readonly IOS_RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-27-3
readonly IPHONE_TYPE_NAME="iPhone 18 Pro"
readonly IPAD_TYPE_NAME="${VETRO_IPAD_TYPE_NAME:-}"
readonly READY_BUILD="${VETRO_READY_BUILD:-}"
readonly DUO_SIMULATOR="${VETRO_DUO_SIMULATOR:-}"
readonly RELEASE_PARTS_ONLY="${VETRO_RELEASE_PARTS_ONLY:-}"
readonly TURNED_FOR_PORTRAIT_ON_OPEN_DUO=1
readonly MIN_PNG_BYTES=1024
readonly SHOWN_TIME=2027-01-15T09:41:00.000+00:00

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PROJECT="$REPO_ROOT/apps/Vetro.xcodeproj"
OUT_ROOT="${VETRO_SCREENS_ROOT:-$REPO_ROOT/.build/screens}"
CLIENT_REGISTRY="$REPO_ROOT/apps/ClientApple/ScreenFixtures/ClientScreen.swift"
HOST_REGISTRY="$REPO_ROOT/apps/HostMacTests/ScreenFixtures/HostScreen.swift"

usage() {
  echo "usage: $0 <client|host|all> [screen ...]" >&2
  echo "Set TEST_RUNNER_VETRO_SCREENS_LANDSCAPE=1 for landscape pictures of the Client." >&2
  echo "Set VETRO_DUO_SIMULATOR to the id of an open iPhone Duo for its pictures too." >&2
  echo "Set VETRO_RELEASE_PARTS_ONLY=1 to show only the functions of a release. A ready build needs VETRO_PARTS= then." >&2
  exit 2
}

fail() {
  echo "error: $*" >&2
  exit 1
}

CURRENT_SIMULATOR=""
cleanup() {
  if [ -n "$CURRENT_SIMULATOR" ]; then
    remove_current_simulator
  fi
}
trap cleanup EXIT

registry_names() {
  sed -n -e 's/^ *case [A-Za-z0-9]* = "\([a-z0-9-]*\)"$/\1/p' -e 's/^ *case \([a-z0-9]*\)$/\1/p' "$1"
}

lists_name() {
  grep -qxF -- "$2" <<<"$1"
}

joined() {
  local IFS=,
  echo "$*"
}

is_booted() {
  xcrun simctl list -j devices \
    | jq -e --arg udid "$1" '[.devices[][] | select(.udid == $udid and .state == "Booted")] | length > 0' >/dev/null
}

simulator_type() {
  xcrun simctl list -j runtimes | jq -r --arg runtime "$IOS_RUNTIME" \
    "[.runtimes[] | select(.identifier == \$runtime) | .supportedDeviceTypes[] | select($1)][0].identifier // empty"
}

set_status_bar() {
  xcrun simctl status_bar "$1" override --time "$SHOWN_TIME" --dataNetwork wifi --wifiMode active \
    --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
}

create_simulator() {
  [ -n "$2" ] || fail "the iOS 27.3 runtime has no simulator type for $1"
  CURRENT_SIMULATOR=$(xcrun simctl create "Vetro Screens $1" "$2" "$IOS_RUNTIME")
  xcrun simctl bootstatus "$CURRENT_SIMULATOR" -b >/dev/null
  xcrun simctl spawn "$CURRENT_SIMULATOR" defaults write com.apple.keyboard.preferences \
    DidShowContinuousPathIntroduction -bool true
  set_status_bar "$CURRENT_SIMULATOR"
}

remove_current_simulator() {
  if is_booted "$CURRENT_SIMULATOR"; then
    xcrun simctl shutdown "$CURRENT_SIMULATOR"
  fi
  xcrun simctl delete "$CURRENT_SIMULATOR"
  CURRENT_SIMULATOR=""
}

expected_pngs() {
  local directory=$1
  shift
  for name in "$@"; do
    echo "$directory/$name-light.png"
    echo "$directory/$name-dark.png"
  done
}

TEST_FAILURES=0

run_client_gallery() {
  local device=$1 simulator=$2 output=$3 names=$4 turned=${5:-}
  mkdir -p "$output"
  if ! TEST_RUNNER_VETRO_SCREENS="$names" TEST_RUNNER_VETRO_SCREENS_OUT="$output" \
    ${turned:+env TEST_RUNNER_VETRO_SCREENS_TURNED=1} xcodebuild test-without-building -project "$PROJECT" -scheme VetroClient \
    -destination "id=$simulator" ${READY_BUILD:+-derivedDataPath "$READY_BUILD"} -parallel-testing-enabled NO \
    -only-testing:VetroClientUITests/ScreenGalleryUITests -quiet; then
    echo "error: the Client gallery failed on the $device simulator" >&2
    TEST_FAILURES=$((TEST_FAILURES + 1))
  fi
}

run_host_gallery() {
  local output=$1 names=$2
  mkdir -p "$output"
  if ! TEST_RUNNER_VETRO_SCREENS="$names" TEST_RUNNER_VETRO_SCREENS_OUT="$output" \
    xcodebuild test -project "$PROJECT" -scheme VetroHost -destination 'platform=macOS' \
    -parallel-testing-enabled NO -only-testing:VetroHostTests/HostScreenGalleryTests -quiet; then
    echo "error: the Host gallery failed" >&2
    TEST_FAILURES=$((TEST_FAILURES + 1))
  fi
}

[ "$#" -ge 1 ] || usage
TARGET=$1
shift
case "$TARGET" in
  client | host | all) ;;
  *) usage ;;
esac
command -v jq >/dev/null || fail "jq is not on PATH"

if [ -n "$RELEASE_PARTS_ONLY" ] && [ -n "$READY_BUILD" ] \
  && [ -n "$(find "$READY_BUILD/Build/Products" -name 'WordLine.strings*' -print -quit)" ]; then
  fail "$READY_BUILD shows functions that a release leaves out. Build it with VETRO_PARTS="
fi

CLIENT_NAMES=$(registry_names "$CLIENT_REGISTRY")
HOST_NAMES=$(registry_names "$HOST_REGISTRY")
[ -n "$CLIENT_NAMES" ] || fail "$CLIENT_REGISTRY lists no screens"
[ -n "$HOST_NAMES" ] || fail "$HOST_REGISTRY lists no screens"

CLIENT_REQUEST=()
HOST_REQUEST=()
if [ "$#" -eq 0 ]; then
  if [ "$TARGET" != host ]; then
    while read -r name; do CLIENT_REQUEST+=("$name"); done <<<"$CLIENT_NAMES"
  fi
  if [ "$TARGET" != client ]; then
    while read -r name; do HOST_REQUEST+=("$name"); done <<<"$HOST_NAMES"
  fi
else
  for name in "$@"; do
    if [ "$TARGET" != host ] && lists_name "$CLIENT_NAMES" "${name%@*}"; then
      CLIENT_REQUEST+=("$name")
    elif [ "$TARGET" != client ] && lists_name "$HOST_NAMES" "$name"; then
      HOST_REQUEST+=("$name")
    else
      fail "unknown $TARGET screen: $name"
    fi
  done
fi

EXPECTED=()
if [ "${#CLIENT_REQUEST[@]}" -gt 0 ]; then
  while read -r file; do EXPECTED+=("$file"); done < <(
    expected_pngs "$OUT_ROOT/client" "${CLIENT_REQUEST[@]}"
    expected_pngs "$OUT_ROOT/client/ipad" "${CLIENT_REQUEST[@]}"
    [ -z "$DUO_SIMULATOR" ] || expected_pngs "$OUT_ROOT/client/duo" "${CLIENT_REQUEST[@]}"
  )
fi
if [ "${#HOST_REQUEST[@]}" -gt 0 ]; then
  while read -r file; do EXPECTED+=("$file"); done < <(expected_pngs "$OUT_ROOT/host" "${HOST_REQUEST[@]}")
fi
rm -f "${EXPECTED[@]}"

(cd "$REPO_ROOT" && xcodegen generate --project apps --quiet)

if [ "${#CLIENT_REQUEST[@]}" -gt 0 ]; then
  IPHONE_TYPE=$(simulator_type ".name == \"$IPHONE_TYPE_NAME\"")
  IPAD_TYPE=$(simulator_type ".productFamily == \"iPad\" and (\"$IPAD_TYPE_NAME\" == \"\" or .name == \"$IPAD_TYPE_NAME\")")
  CLIENT_NAMES_ARGUMENT=$(joined "${CLIENT_REQUEST[@]}")
  create_simulator "$IPHONE_TYPE_NAME" "$IPHONE_TYPE"
  if [ -z "$READY_BUILD" ]; then
    xcodebuild build-for-testing -project "$PROJECT" -scheme VetroClient -destination "id=$CURRENT_SIMULATOR" -quiet \
      -only-testing:VetroClientUITests ${RELEASE_PARTS_ONLY:+VETRO_PARTS=}
  fi
  run_client_gallery "$IPHONE_TYPE_NAME" "$CURRENT_SIMULATOR" "$OUT_ROOT/client" "$CLIENT_NAMES_ARGUMENT"
  remove_current_simulator
  create_simulator iPad "$IPAD_TYPE"
  run_client_gallery iPad "$CURRENT_SIMULATOR" "$OUT_ROOT/client/ipad" "$CLIENT_NAMES_ARGUMENT" "${VETRO_IPAD_TURNED:-}"
  remove_current_simulator
  if [ -n "$DUO_SIMULATOR" ]; then
    set_status_bar "$DUO_SIMULATOR"
    run_client_gallery "iPhone Duo" "$DUO_SIMULATOR" "$OUT_ROOT/client/duo" "$CLIENT_NAMES_ARGUMENT" \
      "$TURNED_FOR_PORTRAIT_ON_OPEN_DUO"
  fi
fi

if [ "${#HOST_REQUEST[@]}" -gt 0 ]; then
  run_host_gallery "$OUT_ROOT/host" "$(joined "${HOST_REQUEST[@]}")"
fi

BAD_PNGS=0
for file in "${EXPECTED[@]}"; do
  if [ ! -f "$file" ]; then
    echo "error: missing $file" >&2
    BAD_PNGS=$((BAD_PNGS + 1))
  elif [ "$(stat -f %z "$file")" -lt "$MIN_PNG_BYTES" ]; then
    echo "error: $file is under 1 KB" >&2
    BAD_PNGS=$((BAD_PNGS + 1))
  fi
done

if [ "$BAD_PNGS" -gt 0 ] || [ "$TEST_FAILURES" -gt 0 ]; then
  fail "$BAD_PNGS of ${#EXPECTED[@]} PNGs are missing or under 1 KB, and $TEST_FAILURES gallery runs failed"
fi
echo "wrote ${#EXPECTED[@]} PNGs under ${OUT_ROOT#"$REPO_ROOT"/}"
