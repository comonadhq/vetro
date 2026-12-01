#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUTPUT_DIR="$REPO_ROOT/dist"
SCHEME="VetroHost"
UNSIGNED=0
NOTARY_PROFILE=""
KEYCHAIN_PATH=""
SIGN_IDENTITY="${VETRO_DEVELOPER_ID_IDENTITY:-Developer ID Application: Comonad Limited (2NXKTJVY86)}"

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
if [ "$UNSIGNED" -eq 1 ]; then
  xcodebuild archive \
    -project apps/Vetro.xcodeproj \
    -scheme "$SCHEME" \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE_PATH" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY=""
else
  xcodebuild archive \
    -project apps/Vetro.xcodeproj \
    -scheme "$SCHEME" \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE_PATH" \
    CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM=2NXKTJVY86 \
    CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
    OTHER_CODE_SIGN_FLAGS="--timestamp"
fi

APP_SRC="$ARCHIVE_PATH/Products/Applications/VetroHost.app"
test -d "$APP_SRC"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_SRC/Contents/Info.plist")
DMG_NAME="VetroHost-${VERSION}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
APP_OUT="$OUTPUT_DIR/VetroHost.app"

rm -rf "$APP_OUT" "$DMG_PATH" "${DMG_PATH}.sha256"
ditto "$APP_SRC" "$APP_OUT"

if [ "$UNSIGNED" -eq 0 ]; then
  codesign --verify --deep --strict --verbose=2 "$APP_OUT"
fi

STAGE_DIR="$WORK_DIR/dmg-root"
mkdir -p "$STAGE_DIR"
ditto "$APP_OUT" "$STAGE_DIR/VetroHost.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "Vetro Host" \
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
  if [ -n "$KEYCHAIN_PATH" ]; then
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --keychain "$KEYCHAIN_PATH" --wait
  else
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  fi
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
fi

(cd "$OUTPUT_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
echo "Packaged $DMG_PATH"
