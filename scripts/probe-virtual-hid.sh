#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SOURCES="$REPO_ROOT/scripts/virtual-hid-probe"
BUNDLE_ID="uk.co.comonad.vetro.hid-probe"
APP_ID="2NXKTJVY86.$BUNDLE_ID"
GAMEPAD_FILE="/System/Library/Extensions/AppleGameControllerPersonality.kext/Contents/Info.plist"
PROFILE=""
IDENTITY=""
GAMEPAD_ID=""
RUN=0

usage() {
  cat <<'USAGE'
Usage: scripts/probe-virtual-hid.sh [--profile <file>] [--identity <sha1>] [--run] [--gamepad-id <vendor>:<product>]

This probe shows where a virtual keyboard types on this Mac.
With no --run it only reads the profile. It makes no device and sends no key.

  --profile <file>     Development profile of the probe for this Mac.
  --identity <sha1>    SHA-1 of the development certificate. With no value, the script finds it.
  --run                Build, sign and start the probe app. A person then starts each row.
  --gamepad-id <v:p>   Device ID for row 12, for example 0x1:0x3. The run with no --run prints one.

The app sends only the letter A, the Globe key, one mouse move and one gamepad button.
It sends no Return key, reads no password and does not use the Keychain.
The script deletes the app and each of its permissions after the run.
It keeps the report in the current folder, also after Control-C.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --profile | --identity | --gamepad-id)
      if [ "$#" -lt 2 ]; then
        echo "$1 needs a value" >&2
        exit 2
      fi
      case "$1" in
        --profile) PROFILE="$2" ;;
        --identity) IDENTITY=$(printf '%s' "$2" | tr 'A-F' 'a-f') ;;
        --gamepad-id) GAMEPAD_ID="$2" ;;
      esac
      shift 2
      ;;
    --run)
      RUN=1
      shift
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

DEVICE=$(system_profiler SPHardwareDataType | sed -n 's/^ *Provisioning UDID: //p')
if [ -z "$PROFILE" ]; then
  echo "Missing: the development profile for $APP_ID with com.apple.developer.hid.virtual.device and this Mac." >&2
  echo "The probe made no device. Read docs/reference/b18-s3-virtual-hid-probe.md for the steps." >&2
  echo "The ID of this Mac is $DEVICE" >&2
  exit 3
fi
if [ -n "$IDENTITY" ] && ! printf '%s' "$IDENTITY" | grep -Eq '^[0-9a-f]{40}$'; then
  echo "--identity needs the SHA-1 of a certificate, with 40 hexadecimal digits" >&2
  exit 2
fi
if [ -n "$GAMEPAD_ID" ] && ! printf '%s' "$GAMEPAD_ID" | grep -Eq '^0x[0-9A-Fa-f]{1,4}:0x[0-9A-Fa-f]{1,4}$'; then
  echo "--gamepad-id needs two hexadecimal numbers with 0x, for example 0x1:0x3" >&2
  exit 2
fi

check_profile() {
  "$REPO_ROOT/scripts/check-host-profile.py" \
    --profile "$PROFILE" \
    --entitlements "$SOURCES/VirtualHidProbe.entitlements" \
    --app-id "$APP_ID" \
    --device "$DEVICE" \
    --certificate-sha1 "$IDENTITY"
}

signing_certificates() {
  security find-identity -v -p codesigning | sed -n 's/^ *[0-9]*) \([0-9A-Fa-f]\{40\}\) .*/\1/p' | tr 'A-F' 'a-f'
}

if [ -z "$IDENTITY" ]; then
  for IDENTITY in $(signing_certificates); do
    if check_profile 2>/dev/null; then break; fi
  done
fi
if [ -z "$IDENTITY" ]; then
  echo "This Mac has no certificate for signing. Make one in Xcode, Settings, Accounts, Manage Certificates" >&2
  exit 1
fi
if ! REFUSAL=$(check_profile 2>&1); then
  echo "$REFUSAL" >&2
  case "$REFUSAL" in
    *"does not list this Mac"*)
      echo "The ID of this Mac is $DEVICE" >&2
      ;;
    *"does not list the"*)
      echo "The profile lists no certificate of this Mac that you can use. In the portal, edit the profile, select each certificate with your name and download it again." >&2
      ;;
    *"does not permit com.apple.developer.hid.virtual.device"*)
      echo "In the portal, select HID Virtual Device (development) in the App ID. Then make the profile again and download it." >&2
      ;;
  esac
  exit 1
fi
if [ "$RUN" -eq 0 ]; then
  if [ -z "$GAMEPAD_ID" ]; then
    GAMEPAD_ID=$("$SOURCES/first_gamepad_id.py" "$GAMEPAD_FILE")
  fi
  echo "The profile is good for this Mac. It made no device. Copy this line to start the probe:"
  echo
  echo "scripts/probe-virtual-hid.sh --profile \"$PROFILE\" --identity $IDENTITY --run${GAMEPAD_ID:+ --gamepad-id $GAMEPAD_ID}"
  exit 0
fi

if [ ! -w "$PWD" ]; then
  echo "The script keeps the report in the current folder, and you cannot write there" >&2
  exit 1
fi
WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-hid-probe.XXXXXX")
APP="$WORK_DIR/VirtualHidProbe.app"
REPORT="$WORK_DIR/report.md"
KEPT_REPORT="$PWD/virtual-hid-report-$(date +%Y%m%d-%H%M%S).md"
password_delay() {
  sysadminctl -screenLock status 2>&1 | sed -n 's/.*screenLock \(delay \)*is //p'
}
DELAY_BEFORE=$(password_delay)
check_password_delay() {
  DELAY_AFTER=$(password_delay)
  echo "- The password delay of the Lock Screen was \`$DELAY_BEFORE\` before the run and \`$DELAY_AFTER\` after it."
  [ "$DELAY_BEFORE" != "$DELAY_AFTER" ] || return 0
  echo "Set the password delay of the Lock Screen back to: $DELAY_BEFORE"
  echo "Open System Settings, Lock Screen, and change the time before macOS asks for the password."
}
keep_report() {
  [ -f "$REPORT" ] || return 0
  cp "$REPORT" "$KEPT_REPORT" || true
  cat "$REPORT" || true
  echo "The report stays in $KEPT_REPORT" || true
}
finish() {
  trap '' INT TERM HUP
  pkill -KILL -f "/$(basename "$WORK_DIR")/" || true
  DELAY_WORDS=$(check_password_delay)
  if [ -f "$REPORT" ]; then
    echo "$DELAY_WORDS" >> "$REPORT"
  else
    echo "$DELAY_WORDS" || true
  fi
  keep_report
  tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true
  rm -rf "$WORK_DIR"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

mkdir -p "$APP/Contents/MacOS"
swiftc -parse-as-library -swift-version 6 -warnings-as-errors \
  "$SOURCES/"*.swift \
  -o "$APP/Contents/MacOS/VirtualHidProbe"
plutil -create xml1 "$APP/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
plutil -insert CFBundleExecutable -string VirtualHidProbe "$APP/Contents/Info.plist"
plutil -insert CFBundleName -string "Virtual HID Probe" "$APP/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$APP/Contents/Info.plist"
plutil -insert CFBundleVersion -string 1 "$APP/Contents/Info.plist"
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
codesign --force --options runtime --timestamp=none \
  --entitlements "$SOURCES/VirtualHidProbe.entitlements" --sign "$IDENTITY" "$APP"

set -- --report "$REPORT"
if [ -n "$GAMEPAD_ID" ]; then
  set -- "$@" --gamepad-id "$GAMEPAD_ID"
fi
open -n -W "$APP" --args "$@" &
OPEN_PID=$!
echo "The probe app starts now. Quit the app at the end. Control-C also keeps the report."
echo "The password delay of the Lock Screen is now: $DELAY_BEFORE"
wait "$OPEN_PID" || true

if [ ! -f "$REPORT" ]; then
  echo "macOS did not start the probe app, so there is no report. Do step 4 of the reference again." >&2
  exit 1
fi
