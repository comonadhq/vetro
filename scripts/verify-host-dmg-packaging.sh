#!/bin/sh
# [control:host-dmg-packaging]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

test -x "$REPO_ROOT/scripts/package-host-dmg.sh"

xcodegen generate --project apps

RELEASE_SETTINGS=$(
  xcodebuild -project apps/Vetro.xcodeproj \
    -scheme VetroHost \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -showBuildSettings 2>/dev/null
)

assert_setting() {
  key="$1"
  expected="$2"
  actual=$(printf '%s\n' "$RELEASE_SETTINGS" | awk -F ' = ' -v k="$key" '$1 ~ ("^[[:space:]]*" k "$") {print $2; exit}')
  if [ "$actual" != "$expected" ]; then
    echo "VetroHost Release setting $key mismatch: expected '$expected', got '$actual'" >&2
    exit 1
  fi
}

verify_host_release_settings() {
  assert_setting "PRODUCT_BUNDLE_IDENTIFIER" "uk.co.comonad.vetro.host"
  assert_setting "DEVELOPMENT_TEAM" "2NXKTJVY86"
  assert_setting "CODE_SIGN_STYLE" "Manual"
  assert_setting "CODE_SIGN_IDENTITY" "Developer ID Application"
  assert_setting "ENABLE_HARDENED_RUNTIME" "YES"
  assert_setting "OTHER_CODE_SIGN_FLAGS" "--timestamp"
  assert_setting "ASSETCATALOG_COMPILER_APPICON_NAME" "AppIcon"
}

verify_host_release_settings

if "$REPO_ROOT/scripts/package-host-dmg.sh" --unsigned --notary-profile fake >/dev/null 2>&1; then
  echo "Expected unsigned notarization request to fail" >&2
  exit 1
fi

TMP_OUT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-dmg-verify.XXXXXX")
MOUNT_POINT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-dmg-mount.XXXXXX")
cleanup() {
  hdiutil detach "$MOUNT_POINT" -quiet >/dev/null 2>&1 || true
  rm -rf "$TMP_OUT" "$MOUNT_POINT"
}
trap cleanup EXIT

"$REPO_ROOT/scripts/package-host-dmg.sh" --unsigned --output-dir "$TMP_OUT"

test -f "$TMP_OUT/VetroHost-0.1.0.dmg"
test -f "$TMP_OUT/VetroHost-0.1.0.dmg.sha256"
(cd "$TMP_OUT" && shasum -a 256 -c VetroHost-0.1.0.dmg.sha256)

hdiutil attach "$TMP_OUT/VetroHost-0.1.0.dmg" -mountpoint "$MOUNT_POINT" -nobrowse -readonly -quiet
test -d "$MOUNT_POINT/VetroHost.app"
test -L "$MOUNT_POINT/Applications"
test -f "$MOUNT_POINT/VetroHost.app/Contents/Resources/Assets.car"
test -f "$MOUNT_POINT/VetroHost.app/Contents/Resources/AppIcon.icns"

echo "VetroHost Release settings and DMG packaging verified."
