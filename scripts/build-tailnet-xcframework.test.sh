#!/usr/bin/env bash
# [control:ci-library-check]
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/vetro-library-check.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

PACKAGE="$WORK/Packages/VetroTailnet"
LIBRARY="$PACKAGE/build/VetroTailnetGo.xcframework"
mkdir -p "$WORK/scripts" "$LIBRARY/ios-arm64"
cp "$REPO_ROOT/scripts/build-tailnet-xcframework.sh" "$WORK/scripts/"
printf 'library' >"$LIBRARY/ios-arm64/libVetroTailnetGo.a"

expect() {
  local wanted=$1 name=$2 status=0
  "$WORK/scripts/build-tailnet-xcframework.sh" --check >"$WORK/out" 2>&1 || status=$?
  if [ "$status" -ne "$wanted" ]; then
    echo "$name: expected exit $wanted, got $status" >&2
    cat "$WORK/out" >&2
    exit 1
  fi
  echo "ok: $name"
}

tree_hash=$(cd "$LIBRARY" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -d ' ' -f 1)
printf 'xcode-build 27B52\nsha256 %s\n' "$tree_hash" >"$PACKAGE/VetroTailnetGo.xcframework.sha256"

expect 0 "the committed library passes"
printf 'changed' >"$LIBRARY/ios-arm64/libVetroTailnetGo.a"
expect 1 "a changed library stops the job"
printf 'library' >"$LIBRARY/ios-arm64/libVetroTailnetGo.a"
printf 'extra' >"$LIBRARY/ios-arm64/extra.a"
expect 1 "an extra file stops the job"
rm -rf "$LIBRARY"
expect 1 "a missing library stops the job"
