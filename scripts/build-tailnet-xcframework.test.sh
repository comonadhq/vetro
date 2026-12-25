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

# [control:ci-library-once]
mkdir -p "$WORK/bin" "$WORK/apps" "$WORK/Config" "$PACKAGE/go"
printf 'go 1.27.4\n' >"$PACKAGE/go/go.mod"
printf 'tag\n' >"$PACKAGE/go/build-tags"
printf '{}' >"$WORK/Config/Package.resolved"
printf '#!/bin/sh\necho "$*" >>"%s/go-calls"\nexit 1\n' "$WORK" >"$WORK/bin/go"
printf '#!/bin/sh\n' >"$WORK/bin/xcodegen"
chmod +x "$WORK/bin/go" "$WORK/bin/xcodegen"

expect_builds() {
  local wanted=$1 name=$2 builds
  : >"$WORK/go-calls"
  PATH="$WORK/bin:$PATH" CI_PRIMARY_REPOSITORY_PATH="$WORK" "$REPO_ROOT/apps/ci_scripts/ci_post_clone.sh" >"$WORK/out" 2>&1 || true
  builds=$(grep -c GOMODCACHE "$WORK/go-calls" || true)
  if [ "$builds" -ne "$wanted" ]; then
    echo "$name: expected $wanted builds, got $builds" >&2
    cat "$WORK/out" >&2
    exit 1
  fi
  echo "ok: $name"
}

expect_builds 1 "the Xcode Cloud setup builds a missing library"
mkdir -p "$LIBRARY/ios-arm64"
printf 'changed' >"$LIBRARY/ios-arm64/libVetroTailnetGo.a"
expect_builds 1 "the Xcode Cloud setup builds a changed library again"
printf 'library' >"$LIBRARY/ios-arm64/libVetroTailnetGo.a"
expect_builds 0 "the Xcode Cloud setup takes the committed library"
cmp "$WORK/Config/Package.resolved" "$WORK/apps/Vetro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

# [control:ci-library-new-checksum]
TOOLS="$WORK/tools"
mkdir -p "$TOOLS" "$PACKAGE/headers"
cat >"$TOOLS/go" <<'STUB'
#!/bin/bash
while [ $# -gt 0 ]; do
  if [ "$1" = -o ]; then printf 'library for %s' "$GOOS" >"$2"; fi
  shift
done
echo stub
STUB
cat >"$TOOLS/xcodebuild" <<'STUB'
#!/bin/bash
if [ "$1" = -version ]; then
  printf 'Xcode 27.2\nBuild version 27B52\n'
  exit
fi
out=${!#}
part=0
while [ $# -gt 0 ]; do
  if [ "$1" = -library ]; then
    part=$((part + 1))
    mkdir -p "$out/part-$part"
    cp "$2" "$out/part-$part/"
  fi
  shift
done
printf '<plist version="1.0"><dict><key>AvailableLibraries</key><array/></dict></plist>' >"$out/Info.plist"
STUB
printf '#!/bin/sh\necho stub\n' >"$TOOLS/xcrun"
printf '#!/bin/sh\n/usr/bin/xcode-select -p 2>/dev/null || echo /\n' >"$TOOLS/xcode-select"
chmod +x "$TOOLS"/*
export PATH="$TOOLS:$PATH"

prove() {
  local wanted=$1 name=$2 status=0
  "$WORK/scripts/build-tailnet-xcframework.sh" --verify >"$WORK/out" 2>&1 || status=$?
  if [ "$status" -ne "$wanted" ]; then
    echo "$name: expected exit $wanted, got $status" >&2
    cat "$WORK/out" >&2
    exit 1
  fi
  echo "ok: $name"
}

prove 1 "a library with a new checksum stops the job"
grep -q "the build checksum differs" "$WORK/out"
NEW_CHECKSUM="$PACKAGE/build/VetroTailnetGo.xcframework.sha256"
diff <(sed -n 's/^file //p' "$NEW_CHECKSUM") <(cd "$LIBRARY" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256)
echo "ok: the new checksum file names each file of the new library"
expect 1 "the committed checksum does not prove the new library"
cp "$NEW_CHECKSUM" "$PACKAGE/VetroTailnetGo.xcframework.sha256"
expect 0 "the checksum file beside the new library proves it"
prove 0 "the next job proves the new library"
