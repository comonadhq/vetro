#!/usr/bin/env bash
set -euo pipefail
# ar writes the file mode of each object into its archive member header.
umask 022

readonly MIN_OS_VERSION=26.0
readonly FRAMEWORK_NAME=VetroTailnetGo
readonly LIBRARY_FILE=libVetroTailnetGo.a

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
PACKAGE_DIR="$REPO_ROOT/Packages/VetroTailnet"
CHECKSUM_FILE="$PACKAGE_DIR/$FRAMEWORK_NAME.xcframework.sha256"
OUTPUT_DIR="$PACKAGE_DIR/build"

readonly SLICES=(
  "macos macosx arm64 arm64-apple-macos$MIN_OS_VERSION"
  "macos macosx amd64 x86_64-apple-macos$MIN_OS_VERSION"
  "ios iphoneos arm64 arm64-apple-ios$MIN_OS_VERSION"
  "ios-simulator iphonesimulator arm64 arm64-apple-ios$MIN_OS_VERSION-simulator"
  "ios-simulator iphonesimulator amd64 x86_64-apple-ios$MIN_OS_VERSION-simulator"
)
readonly PLATFORMS=(ios ios-simulator macos)

usage() {
  echo "usage: $0 [--verify | --check | --write-checksum]" >&2
  exit 2
}

fail() {
  echo "error: $*" >&2
  exit 1
}

MODE=build
if [ "$#" -gt 1 ]; then usage; fi
case "${1:-}" in
  "") ;;
  --verify) MODE=verify ;;
  --check) MODE=check ;;
  --write-checksum) MODE=write-checksum ;;
  *) usage ;;
esac

tree_manifest() {
  (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256)
}

tree_hash() {
  tree_manifest "$1" | shasum -a 256 | cut -d ' ' -f 1
}

committed_field() {
  [ -f "$CHECKSUM_FILE" ] || fail "$CHECKSUM_FILE is missing; run $0 --write-checksum"
  sed -n "s/^$1 //p" "$CHECKSUM_FILE"
}

if [ "$MODE" = check ]; then
  [ -d "$OUTPUT_DIR/$FRAMEWORK_NAME.xcframework" ] || fail "$OUTPUT_DIR has no $FRAMEWORK_NAME.xcframework"
  actual=$(tree_hash "$OUTPUT_DIR/$FRAMEWORK_NAME.xcframework")
  expected=$(committed_field sha256)
  [ "$actual" = "$expected" ] || fail "$FRAMEWORK_NAME.xcframework has sha256 $actual, but $CHECKSUM_FILE has $expected"
  echo "checked: $FRAMEWORK_NAME.xcframework sha256 $actual"
  exit 0
fi

GO_BIN=$(command -v go) || fail "go is not on PATH"
GO_DIRECTIVE=$(sed -n 's/^go //p' "$PACKAGE_DIR/go/go.mod")
[ -n "$GO_DIRECTIVE" ] || fail "$PACKAGE_DIR/go/go.mod has no go directive"
GO_TAGS_FILE="$PACKAGE_DIR/go/build-tags"
[ -f "$GO_TAGS_FILE" ] || fail "$GO_TAGS_FILE is missing"
GO_TAGS=$(tr -d '[:space:]' <"$GO_TAGS_FILE")
[ -n "$GO_TAGS" ] || fail "$GO_TAGS_FILE has no build tags"
TOOLCHAIN="go$GO_DIRECTIVE"
GOMODCACHE_DIR=$("$GO_BIN" env GOMODCACHE)
GOPROXY_VALUE=$("$GO_BIN" env GOPROXY)
DEVELOPER_DIR_VALUE=$(xcode-select -p)

WORK_ROOTS=()
cleanup() {
  for root in "${WORK_ROOTS[@]+"${WORK_ROOTS[@]}"}"; do
    rm -rf "$root"
  done
}
trap cleanup EXIT

new_work_root() {
  WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-tailnet.XXXXXX")
  WORK_ROOTS+=("$WORK_ROOT")
}

run_fixed_env() {
  env -i \
    HOME="$HOME" \
    PATH="$(dirname "$GO_BIN"):/usr/bin:/bin:/usr/sbin:/sbin" \
    DEVELOPER_DIR="$DEVELOPER_DIR_VALUE" \
    LC_ALL=C \
    TZ=UTC \
    ZERO_AR_DATE=1 \
    SOURCE_DATE_EPOCH=0 \
    GOTOOLCHAIN="$TOOLCHAIN" \
    GOFLAGS=-mod=readonly \
    GOMODCACHE="$GOMODCACHE_DIR" \
    GOPROXY="$GOPROXY_VALUE" \
    GOTELEMETRY=off \
    "$@"
}

print_toolchain() {
  echo "go: $(run_fixed_env go env GOVERSION)"
  echo "go build tags: $GO_TAGS"
  echo "xcode build: $XCODE_BUILD"
  echo "clang: $(xcrun --sdk macosx clang --version | head -n 1)"
  local sdk
  for sdk in macosx iphoneos iphonesimulator; do
    echo "sdk $sdk: $(xcrun --sdk "$sdk" --show-sdk-version)"
  done
}

build_slice() {
  local src=$1 out=$2 gocache=$3 sdk=$4 goarch=$5 target=$6
  local goos=ios sysroot cc prefix_map
  if [ "$sdk" = macosx ]; then goos=darwin; fi
  sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
  cc=$(xcrun --sdk "$sdk" --find clang)
  prefix_map="-ffile-prefix-map=$src=. -fdebug-prefix-map=$src=."
  prefix_map+=" -ffile-prefix-map=$GOMODCACHE_DIR=/gomodcache -fdebug-prefix-map=$GOMODCACHE_DIR=/gomodcache"
  prefix_map+=" -ffile-prefix-map=$GOROOT_DIR=/goroot -fdebug-prefix-map=$GOROOT_DIR=/goroot"
  prefix_map+=" -ffile-prefix-map=$gocache=/gocache -fdebug-prefix-map=$gocache=/gocache"
  mkdir -p "$(dirname "$out")"
  run_fixed_env \
    GOCACHE="$gocache" \
    CGO_ENABLED=1 \
    GOOS="$goos" \
    GOARCH="$goarch" \
    CC="$cc" \
    CGO_CFLAGS="-isysroot $sysroot -target $target -O2 $prefix_map" \
    CGO_LDFLAGS="-isysroot $sysroot -target $target" \
    go -C "$src" build \
    -buildmode=c-archive \
    -tags "$GO_TAGS" \
    -trimpath \
    -buildvcs=false \
    -ldflags='-buildid= -s -w' \
    -o "$out" \
    ./capi
  rm -f "${out%.a}.h"
}

build_xcframework() {
  local work=$1 gocache=$2
  local src="$work/src" slice platform sdk goarch target
  mkdir -p "$src"
  cp -R "$PACKAGE_DIR/go" "$src/go"
  cp -R "$PACKAGE_DIR/headers" "$src/headers"

  for slice in "${SLICES[@]}"; do
    read -r platform sdk goarch target <<<"$slice"
    echo "building $platform $goarch" >&2
    build_slice "$src/go" "$work/slices/$platform-$goarch/$LIBRARY_FILE" "$gocache" "$sdk" "$goarch" "$target" >&2
  done

  local args=()
  for platform in "${PLATFORMS[@]}"; do
    local inputs=() slice_platform
    for slice in "${SLICES[@]}"; do
      read -r slice_platform sdk goarch target <<<"$slice"
      if [ "$slice_platform" = "$platform" ]; then
        inputs+=("$work/slices/$platform-$goarch/$LIBRARY_FILE")
      fi
    done
    mkdir -p "$work/platforms/$platform"
    run_fixed_env xcrun lipo -create "${inputs[@]}" -output "$work/platforms/$platform/$LIBRARY_FILE"
    args+=(-library "$work/platforms/$platform/$LIBRARY_FILE" -headers "$src/headers")
  done
  run_fixed_env xcodebuild -create-xcframework "${args[@]}" -output "$work/$FRAMEWORK_NAME.xcframework" >&2
  sort_xcframework_info_plist "$work/$FRAMEWORK_NAME.xcframework/Info.plist"
}

# xcodebuild -create-xcframework writes AvailableLibraries in a different order on each run.
sort_xcframework_info_plist() {
  run_fixed_env python3 -I -c '
import plistlib, sys
with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
for library in info["AvailableLibraries"]:
    library["SupportedArchitectures"].sort()
info["AvailableLibraries"].sort(key=lambda library: library["LibraryIdentifier"])
with open(sys.argv[1], "wb") as target:
    plistlib.dump(info, target, sort_keys=True)
' "$1"
}

write_checksum_file() {
  {
    printf 'xcode-build %s\nsha256 %s\n' "$XCODE_BUILD" "$2"
    tree_manifest "$1" | sed 's/^/file /'
  } >"$CHECKSUM_FILE"
}

install_output() {
  rm -rf "$OUTPUT_DIR/$FRAMEWORK_NAME.xcframework"
  mkdir -p "$OUTPUT_DIR"
  mv "$1/$FRAMEWORK_NAME.xcframework" "$OUTPUT_DIR/"
}


GOROOT_DIR=$(run_fixed_env go env GOROOT)
XCODE_BUILD=$(run_fixed_env xcodebuild -version | sed -n 's/^Build version //p')
[ -n "$XCODE_BUILD" ] || fail "xcodebuild -version printed no build version"
print_toolchain

case "$MODE" in
  build | write-checksum)
    new_work_root
    work=$WORK_ROOT
    build_xcframework "$work" "$("$GO_BIN" env GOCACHE)"
    hash=$(tree_hash "$work/$FRAMEWORK_NAME.xcframework")
    if [ "$MODE" = write-checksum ]; then
      write_checksum_file "$work/$FRAMEWORK_NAME.xcframework" "$hash"
      echo "wrote $CHECKSUM_FILE"
    fi
    install_output "$work"
    echo "$FRAMEWORK_NAME.xcframework sha256 $hash"
    ;;
  verify)
    expected_xcode=$(committed_field xcode-build)
    if [ "$expected_xcode" != "$XCODE_BUILD" ]; then
      fail "$CHECKSUM_FILE belongs to Xcode build ${expected_xcode:-<none>}, but DEVELOPER_DIR $DEVELOPER_DIR_VALUE is Xcode build $XCODE_BUILD"
    fi
    new_work_root
    first="$WORK_ROOT/first"
    new_work_root
    second="$WORK_ROOT/second-build-at-another-path"
    build_xcframework "$first" "$first/gocache"
    build_xcframework "$second" "$second/gocache"
    first_hash=$(tree_hash "$first/$FRAMEWORK_NAME.xcframework")
    second_hash=$(tree_hash "$second/$FRAMEWORK_NAME.xcframework")
    echo "first build  sha256 $first_hash"
    echo "second build sha256 $second_hash"
    if [ "$first_hash" != "$second_hash" ]; then
      diff <(cd "$first" && find "$FRAMEWORK_NAME.xcframework" -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256) \
        <(cd "$second" && find "$FRAMEWORK_NAME.xcframework" -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256) >&2 || true
      fail "two builds at different paths gave different checksums"
    fi
    expected=$(committed_field sha256)
    echo "committed    sha256 $expected"
    if [ "$first_hash" != "$expected" ]; then
      diff <(sed -n 's/^file //p' "$CHECKSUM_FILE") <(tree_manifest "$first/$FRAMEWORK_NAME.xcframework") >&2 || true
      install_output "$first"
      fail "the build checksum differs from $CHECKSUM_FILE"
    fi
    install_output "$first"
    echo "verified: two builds match each other and the committed checksum"
    ;;
esac
