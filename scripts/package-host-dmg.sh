#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUTPUT_DIR="$REPO_ROOT/dist"
SCHEME="VetroHost"
UNSIGNED=0
NOTARY_PROFILE=""
KEYCHAIN_PATH=""
SIGN_IDENTITY="${VETRO_DEVELOPER_ID_IDENTITY:-Developer ID Application: Comonad Limited (2NXKTJVY86)}"
EXPECTED_TEAM_ID="${VETRO_DEVELOPMENT_TEAM:-2NXKTJVY86}"
RELEASE_VERSION=""
BUILD_NUMBER=""
SPARKLE_PUBLIC_KEY=""
SPARKLE_FEED_URL=""
DERIVED_DATA_PATH=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --scheme)
      SCHEME="$2"
      shift 2
      ;;
    --identity)
      SIGN_IDENTITY="$2"
      shift 2
      ;;
    --notary-profile)
      NOTARY_PROFILE="$2"
      shift 2
      ;;
    --keychain)
      KEYCHAIN_PATH="$2"
      shift 2
      ;;
    --version)
      RELEASE_VERSION="$2"
      shift 2
      ;;
    --build-number)
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --sparkle-public-key)
      SPARKLE_PUBLIC_KEY="$2"
      shift 2
      ;;
    --sparkle-feed-url)
      SPARKLE_FEED_URL="$2"
      shift 2
      ;;
    --derived-data)
      DERIVED_DATA_PATH="$2"
      shift 2
      ;;
    --unsigned)
      UNSIGNED=1
      shift
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [ "$UNSIGNED" -eq 1 ] && [ -n "$NOTARY_PROFILE" ]; then
  echo "Cannot notarize an unsigned DMG" >&2
  exit 1
fi

if [ -n "$RELEASE_VERSION" ] && [ -z "$BUILD_NUMBER" ]; then
  echo "--version requires --build-number" >&2
  exit 1
fi

if [ -z "$RELEASE_VERSION" ] && [ -n "$BUILD_NUMBER" ]; then
  echo "--build-number requires --version" >&2
  exit 1
fi

if [ -n "$RELEASE_VERSION" ]; then
  "$REPO_ROOT/scripts/parse-release-version.sh" "v$RELEASE_VERSION" >/dev/null
  case "$BUILD_NUMBER" in
    ''|*[!0-9]*)
      echo "Invalid --build-number: $BUILD_NUMBER" >&2
      exit 1
      ;;
  esac
  if [ "$BUILD_NUMBER" -le 0 ]; then
    echo "Invalid --build-number: must be positive" >&2
    exit 1
  fi
fi

validate_ed25519_public_key() {
  python3 - "$1" <<'PY'
import base64
import sys

raw = sys.argv[1].strip()
if not raw:
    sys.exit(1)
try:
    decoded = base64.b64decode(raw, validate=True)
except Exception:
    sys.exit(1)
sys.exit(0 if len(decoded) == 32 else 1)
PY
}

codesign_hardened() {
  target_path="$1"
  preserve_entitlements="$2"
  if [ "$preserve_entitlements" = "yes" ]; then
    if [ -n "$KEYCHAIN_PATH" ]; then
      codesign --force --options runtime --timestamp --preserve-metadata=entitlements \
        --keychain "$KEYCHAIN_PATH" --sign "$SIGN_IDENTITY" "$target_path"
    else
      codesign --force --options runtime --timestamp --preserve-metadata=entitlements \
        --sign "$SIGN_IDENTITY" "$target_path"
    fi
  else
    if [ -n "$KEYCHAIN_PATH" ]; then
      codesign --force --options runtime --timestamp \
        --keychain "$KEYCHAIN_PATH" --sign "$SIGN_IDENTITY" "$target_path"
    else
      codesign --force --options runtime --timestamp \
        --sign "$SIGN_IDENTITY" "$target_path"
    fi
  fi
}

verify_hardened_signature() {
  target_path="$1"
  info=$(codesign -dv --verbose=4 "$target_path" 2>&1)
  if ! printf '%s\n' "$info" | grep -q "TeamIdentifier=$EXPECTED_TEAM_ID"; then
    echo "Signature TeamIdentifier mismatch for $target_path" >&2
    printf '%s\n' "$info" >&2
    exit 1
  fi
  if ! printf '%s\n' "$info" | grep -Eq "flags=.*runtime"; then
    echo "Hardened Runtime flag missing for $target_path" >&2
    printf '%s\n' "$info" >&2
    exit 1
  fi
  if ! printf '%s\n' "$info" | grep -q "Timestamp="; then
    echo "Secure timestamp missing for $target_path" >&2
    printf '%s\n' "$info" >&2
    exit 1
  fi
}

sign_sparkle_inside_out() {
  app_bundle="$1"
  sparkle_fw="$app_bundle/Contents/Frameworks/Sparkle.framework"
  if [ ! -d "$sparkle_fw" ]; then
    echo "Expected Sparkle.framework inside $app_bundle" >&2
    exit 1
  fi
  sparkle_ver="$sparkle_fw/Versions/B"
  if [ ! -d "$sparkle_ver" ]; then
    sparkle_ver="$sparkle_fw/Versions/Current"
  fi
  test -d "$sparkle_ver"

  for xpc in "$sparkle_ver/XPCServices/Installer.xpc" "$sparkle_ver/XPCServices/Downloader.xpc"; do
    test -d "$xpc"
    codesign_hardened "$xpc" "yes"
  done
  test -f "$sparkle_ver/Autoupdate"
  codesign_hardened "$sparkle_ver/Autoupdate" "no"
  test -d "$sparkle_ver/Updater.app"
  codesign_hardened "$sparkle_ver/Updater.app" "no"
  test -f "$sparkle_ver/Sparkle"
  codesign_hardened "$sparkle_ver/Sparkle" "no"
  codesign_hardened "$sparkle_fw" "no"
  codesign_hardened "$app_bundle" "no"

  codesign --verify --deep --strict --verbose=2 "$app_bundle"
  for target in \
    "$sparkle_ver/XPCServices/Installer.xpc" \
    "$sparkle_ver/XPCServices/Downloader.xpc" \
    "$sparkle_ver/Autoupdate" \
    "$sparkle_ver/Updater.app" \
    "$sparkle_fw" \
    "$app_bundle"; do
    verify_hardened_signature "$target"
  done
}

notarize_path() {
  artifact_path="$1"
  if [ -n "$KEYCHAIN_PATH" ]; then
    xcrun notarytool submit "$artifact_path" --keychain-profile "$NOTARY_PROFILE" --keychain "$KEYCHAIN_PATH" --wait
  else
    xcrun notarytool submit "$artifact_path" --keychain-profile "$NOTARY_PROFILE" --wait
  fi
}

cd "$REPO_ROOT"
mkdir -p "$OUTPUT_DIR"

if [ ! -d "$REPO_ROOT/apps/Vetro.xcodeproj" ]; then
  xcodegen generate --project apps
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-host-dmg.XXXXXX")
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

ARCHIVE_PATH="$WORK_DIR/VetroHost.xcarchive"
set -- xcodebuild archive \
  -project apps/Vetro.xcodeproj \
  -scheme "$SCHEME" \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH"

if [ -n "$DERIVED_DATA_PATH" ]; then
  set -- "$@" -derivedDataPath "$DERIVED_DATA_PATH"
fi

if [ "$UNSIGNED" -eq 1 ]; then
  set -- "$@" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY=""
else
  set -- "$@" \
    CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM="$EXPECTED_TEAM_ID" \
    CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
    OTHER_CODE_SIGN_FLAGS="--timestamp"
fi

if [ -n "$RELEASE_VERSION" ]; then
  set -- "$@" \
    MARKETING_VERSION="$RELEASE_VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER"
fi

if [ -n "$SPARKLE_PUBLIC_KEY" ]; then
  if ! validate_ed25519_public_key "$SPARKLE_PUBLIC_KEY"; then
    echo "Invalid --sparkle-public-key: expected base64-encoded 32-byte Ed25519 public key" >&2
    exit 1
  fi
  set -- "$@" VETRO_SPARKLE_PUBLIC_ED_KEY="$SPARKLE_PUBLIC_KEY"
fi

if [ -n "$SPARKLE_FEED_URL" ]; then
  set -- "$@" VETRO_SPARKLE_FEED_URL="$SPARKLE_FEED_URL"
fi

"$@"

APP_SRC="$ARCHIVE_PATH/Products/Applications/VetroHost.app"
test -d "$APP_SRC"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_SRC/Contents/Info.plist")
ACTUAL_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_SRC/Contents/Info.plist")
if [ -n "$RELEASE_VERSION" ] && [ "$VERSION" != "$RELEASE_VERSION" ]; then
  echo "Archived CFBundleShortVersionString '$VERSION' != expected '$RELEASE_VERSION'" >&2
  exit 1
fi
if [ -n "$BUILD_NUMBER" ] && [ "$ACTUAL_BUILD" != "$BUILD_NUMBER" ]; then
  echo "Archived CFBundleVersion '$ACTUAL_BUILD' != expected '$BUILD_NUMBER'" >&2
  exit 1
fi

if [ "$UNSIGNED" -eq 0 ]; then
  BUILT_ED_KEY=$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$APP_SRC/Contents/Info.plist" 2>/dev/null || true)
  if ! validate_ed25519_public_key "$BUILT_ED_KEY"; then
    echo "Signed release requires a valid 32-byte base64 SUPublicEDKey in VetroHost.app/Contents/Info.plist" >&2
    exit 1
  fi
fi

DMG_NAME="VetroHost-${VERSION}.dmg"
ZIP_NAME="VetroHost-${VERSION}.zip"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
ZIP_PATH="$OUTPUT_DIR/$ZIP_NAME"
APP_OUT="$OUTPUT_DIR/VetroHost.app"

rm -rf "$APP_OUT" "$DMG_PATH" "${DMG_PATH}.sha256" "$ZIP_PATH" "${ZIP_PATH}.sha256"
ditto "$APP_SRC" "$APP_OUT"

if [ "$UNSIGNED" -eq 0 ]; then
  sign_sparkle_inside_out "$APP_OUT"
fi

if [ -n "$NOTARY_PROFILE" ]; then
  PRE_STAPLE_ZIP="$WORK_DIR/VetroHost-notary-upload.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP_OUT" "$PRE_STAPLE_ZIP"
  notarize_path "$PRE_STAPLE_ZIP"
  xcrun stapler staple "$APP_OUT"
  xcrun stapler validate "$APP_OUT"
fi

ditto -c -k --sequesterRsrc --keepParent "$APP_OUT" "$ZIP_PATH"

STAGE_DIR="$WORK_DIR/dmg-root"
mkdir -p "$STAGE_DIR"
ditto "$APP_OUT" "$STAGE_DIR/VetroHost.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "Vetro for Mac" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

if [ "$UNSIGNED" -eq 0 ]; then
  if [ -n "$KEYCHAIN_PATH" ]; then
    codesign --force --timestamp --keychain "$KEYCHAIN_PATH" --sign "$SIGN_IDENTITY" "$DMG_PATH"
  else
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
  fi
  codesign --verify --verbose=2 "$DMG_PATH"
fi

if [ -n "$NOTARY_PROFILE" ]; then
  notarize_path "$DMG_PATH"
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
fi

(cd "$OUTPUT_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
(cd "$OUTPUT_DIR" && shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256")
echo "Packaged $DMG_PATH and $ZIP_PATH"
