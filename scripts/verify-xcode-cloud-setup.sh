#!/bin/sh
# [control:xcode-cloud-post-clone]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

XCCONFIG_OVERRIDE="$REPO_ROOT/Config/XcodeCloud.xcconfig"
TMP_XCCLOUD=$(mktemp -d "${TMPDIR:-/tmp}/vetro-xccloud-verify.XXXXXX")
cleanup() {
  rm -f "$XCCONFIG_OVERRIDE"
  rm -rf "$TMP_XCCLOUD"
}
trap cleanup EXIT

test -x "$REPO_ROOT/apps/ci_scripts/ci_post_clone.sh"
test -f "$REPO_ROOT/Config/Package.resolved"

if CI_BUILD_NUMBER=abc "$REPO_ROOT/apps/ci_scripts/ci_post_clone.sh" >/dev/null 2>&1; then
  echo "Expected non-numeric CI_BUILD_NUMBER to fail" >&2
  exit 1
fi

if CI_BUILD_NUMBER=0 "$REPO_ROOT/apps/ci_scripts/ci_post_clone.sh" >/dev/null 2>&1; then
  echo "Expected zero CI_BUILD_NUMBER to fail" >&2
  exit 1
fi

GENERATED_RESOLVED="$REPO_ROOT/apps/Vetro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
rm -f "$GENERATED_RESOLVED"
CI_BUILD_NUMBER=42 "$REPO_ROOT/apps/ci_scripts/ci_post_clone.sh"

test -f "$REPO_ROOT/apps/Vetro.xcodeproj/xcshareddata/xcschemes/VetroClient.xcscheme"
test -f "$GENERATED_RESOLVED"
cmp -s "$REPO_ROOT/Config/Package.resolved" "$GENERATED_RESOLVED"

xcodebuild -resolvePackageDependencies \
  -project apps/Vetro.xcodeproj \
  -scheme VetroClient \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$TMP_XCCLOUD/dd" \
  -clonedSourcePackagesDirPath "$TMP_XCCLOUD/spm" \
  -disableAutomaticPackageResolution \
  -onlyUsePackageVersionsFromResolvedFile >/dev/null

RELEASE_SETTINGS=$(
  xcodebuild -project apps/Vetro.xcodeproj \
    -scheme VetroClient \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -showBuildSettings 2>/dev/null
)

assert_setting() {
  key="$1"
  expected="$2"
  actual=$(printf '%s\n' "$RELEASE_SETTINGS" | awk -F ' = ' -v k="$key" '$1 ~ ("^[[:space:]]*" k "$") {print $2; exit}')
  if [ "$actual" != "$expected" ]; then
    echo "Release setting $key mismatch: expected '$expected', got '$actual'" >&2
    exit 1
  fi
}

verify_release_metadata() {
  assert_setting "PRODUCT_BUNDLE_IDENTIFIER" "uk.co.comonad.vetro.client"
  assert_setting "DEVELOPMENT_TEAM" "2NXKTJVY86"
  assert_setting "CODE_SIGN_STYLE" "Automatic"
  assert_setting "CODE_SIGN_IDENTITY" "Apple Development"
  assert_setting "MARKETING_VERSION" "1.0"
  assert_setting "CURRENT_PROJECT_VERSION" "42"
  assert_setting "ASSETCATALOG_COMPILER_APPICON_NAME" "AppIcon"

  test -f "$REPO_ROOT/apps/ClientApple/PrivacyInfo.xcprivacy"
  plutil -lint "$REPO_ROOT/apps/ClientApple/PrivacyInfo.xcprivacy" >/dev/null
}

verify_release_metadata

rm -f "$XCCONFIG_OVERRIDE"
"$REPO_ROOT/apps/ci_scripts/ci_post_clone.sh"
echo "Xcode Cloud post-clone, Package.resolved, and Release settings verified."
