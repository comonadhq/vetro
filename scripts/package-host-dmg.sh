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
PROVISIONING_PROFILE=""
HOST_ENTITLEMENTS="$REPO_ROOT/apps/HostMac/VetroHost.entitlements"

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
    --provisioning-profile)
      case "$2" in
        /*) PROVISIONING_PROFILE="$2" ;;
        *) PROVISIONING_PROFILE="$PWD/$2" ;;
      esac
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

if [ "$UNSIGNED" -eq 1 ] && [ -n "$PROVISIONING_PROFILE" ]; then
  echo "Cannot put a profile into an unsigned app" >&2
  exit 1
fi

check_profile() {
  "$REPO_ROOT/scripts/check-host-profile.py" \
    --profile "$PROVISIONING_PROFILE" \
    --entitlements "$HOST_ENTITLEMENTS" \
    "$@"
}

if [ -n "$PROVISIONING_PROFILE" ]; then
  check_profile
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
  shift 2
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
      codesign --force --options runtime --timestamp "$@" \
        --keychain "$KEYCHAIN_PATH" --sign "$SIGN_IDENTITY" "$target_path"
    else
      codesign --force --options runtime --timestamp "$@" \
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

prepare_host_voice() {
  python3 - "$1" "$HOST_ENTITLEMENTS" "$WORK_DIR/audio.plist" <<'PY'
import os
import plistlib
import sys
from pathlib import Path

app, source, audio = map(Path, sys.argv[1:])
contents = app / "Contents"
purpose = plistlib.loads((contents / "Info.plist").read_bytes()).get("NSMicrophoneUsageDescription")
if not isinstance(purpose, str) or not purpose.strip():
    sys.exit("Missing NSMicrophoneUsageDescription for Mac voice control")
runtime = contents / "Frameworks/whisper.framework/whisper"
if not runtime.is_file() or not os.access(runtime, os.X_OK):
    sys.exit("Missing executable whisper.framework/whisper for offline dictation")
key = "com.apple.security.device.audio-input"
if plistlib.loads(source.read_bytes()).get(key) is not True:
    sys.exit(f"Missing {key} for Mac voice control")
audio.write_bytes(plistlib.dumps({key: True}))
PY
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
  for runtime in llama whisper; do
    local_model_fw="$app_bundle/Contents/Frameworks/$runtime.framework"
    test -f "$local_model_fw/$runtime"
    codesign_hardened "$local_model_fw" "no"
    verify_hardened_signature "$local_model_fw"
  done
  keeper="$app_bundle/Contents/Library/LoginItems/VetroKeeper.app"
  test -d "$keeper"
  codesign_hardened "$keeper" "no"
  ask="$app_bundle/Contents/Helpers/VetroAsk"
  test -f "$ask"
  codesign_hardened "$ask" "no"
  if [ -n "$PROVISIONING_PROFILE" ]; then
    check_profile --app "$app_bundle"
    cp "$PROVISIONING_PROFILE" "$app_bundle/Contents/embedded.provisionprofile"
    codesign_hardened "$app_bundle" "no" --entitlements "$HOST_ENTITLEMENTS"
    check_profile --signed-app "$app_bundle"
  else
    codesign_hardened "$app_bundle" "no" --entitlements "$WORK_DIR/audio.plist"
    codesign -d --entitlements - --xml "$app_bundle" > "$WORK_DIR/signed-audio.plist"
    python3 - "$WORK_DIR/audio.plist" "$WORK_DIR/signed-audio.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

expected, signed = (plistlib.loads(Path(name).read_bytes() or plistlib.dumps({})) for name in sys.argv[1:])
if signed != expected:
    sys.exit("Expected only microphone access on a Host without a profile")
PY
  fi

  codesign --verify --deep --strict --verbose=2 "$app_bundle"
  for target in \
    "$sparkle_ver/XPCServices/Installer.xpc" \
    "$sparkle_ver/XPCServices/Downloader.xpc" \
    "$sparkle_ver/Autoupdate" \
    "$sparkle_ver/Updater.app" \
    "$sparkle_fw" \
    "$keeper" \
    "$ask" \
    "$app_bundle"; do
    verify_hardened_signature "$target"
  done
}

install_and_verify_notices() {
  app_bundle="$1"
  python3 "$REPO_ROOT/scripts/package-host-notices.py" \
    --app "$app_bundle" \
    --repo-root "$REPO_ROOT" \
    --derived-data "$EFFECTIVE_DERIVED_DATA"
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
CANCEL_FILE="$WORK_DIR/cancelled"
GATE_FIFO="$WORK_DIR/publish.gate"
PUB_PID=""
PENDING_SIG=""
cleanup() {
  exec 3>&- 2>/dev/null || true
  rm -rf "$WORK_DIR"
}
defer_signal() {
  PENDING_SIG="$1"
}
handle_signal() {
  sig="$1"
  if [ -d "$WORK_DIR" ]; then
    : > "$CANCEL_FILE"
    printf 'C' >&3 2>/dev/null || true
  fi
  if [ -n "$PUB_PID" ]; then
    kill -TERM "$PUB_PID" 2>/dev/null || true
    wait "$PUB_PID" || true
  fi
  cleanup
  trap - EXIT "$sig"
  kill -"$sig" "$$"
}
trap cleanup EXIT
trap 'handle_signal TERM' TERM
trap 'handle_signal INT' INT
trap 'handle_signal HUP' HUP

EFFECTIVE_DERIVED_DATA="${DERIVED_DATA_PATH:-$WORK_DIR/derived-data}"
ARCHIVE_PATH="$WORK_DIR/VetroHost.xcarchive"
set -- xcodebuild archive \
  -project apps/Vetro.xcodeproj \
  -scheme "$SCHEME" \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$EFFECTIVE_DERIVED_DATA" \
  -archivePath "$ARCHIVE_PATH"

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
prepare_host_voice "$APP_SRC"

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

STAGE_OUT="$WORK_DIR/out"
STAGED_APP="$STAGE_OUT/VetroHost.app"
STAGED_ZIP="$STAGE_OUT/$ZIP_NAME"
STAGED_DMG="$STAGE_OUT/$DMG_NAME"
mkdir -p "$STAGE_OUT"

ditto "$APP_SRC" "$STAGED_APP"
install_and_verify_notices "$STAGED_APP"

if [ "$UNSIGNED" -eq 0 ]; then
  sign_sparkle_inside_out "$STAGED_APP"
fi

if [ -n "$NOTARY_PROFILE" ]; then
  PRE_STAPLE_ZIP="$WORK_DIR/VetroHost-notary-upload.zip"
  ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$PRE_STAPLE_ZIP"
  notarize_path "$PRE_STAPLE_ZIP"
  xcrun stapler staple "$STAGED_APP"
  xcrun stapler validate "$STAGED_APP"
fi

ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$STAGED_ZIP"

STAGE_DIR="$WORK_DIR/dmg-root"
mkdir -p "$STAGE_DIR"
ditto "$STAGED_APP" "$STAGE_DIR/VetroHost.app"
cp "$STAGED_APP/Contents/Resources/THIRD-PARTY-NOTICES.txt" "$STAGE_DIR/THIRD-PARTY-NOTICES.txt"
ln -s /Applications "$STAGE_DIR/Applications"

diskutil image create from \
  --format UDZO \
  --volumeName "Vetro for Mac" \
  "$STAGE_DIR" \
  "$STAGED_DMG"

if [ "$UNSIGNED" -eq 0 ]; then
  if [ -n "$KEYCHAIN_PATH" ]; then
    codesign --force --timestamp --keychain "$KEYCHAIN_PATH" --sign "$SIGN_IDENTITY" "$STAGED_DMG"
  else
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$STAGED_DMG"
  fi
  codesign --verify --verbose=2 "$STAGED_DMG"
fi

if [ -n "$NOTARY_PROFILE" ]; then
  notarize_path "$STAGED_DMG"
  xcrun stapler staple "$STAGED_DMG"
  xcrun stapler validate "$STAGED_DMG"
fi

(cd "$STAGE_OUT" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
(cd "$STAGE_OUT" && shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256")

mkfifo "$GATE_FIFO"
exec 3<>"$GATE_FIFO"
PENDING_SIG=""
trap 'defer_signal TERM' TERM
trap 'defer_signal INT' INT
trap 'defer_signal HUP' HUP
python3 - "$OUTPUT_DIR" "$STAGE_OUT" "$DMG_NAME" "$ZIP_NAME" "$CANCEL_FILE" "$GATE_FIFO" 3>&- <<'PY' &
from __future__ import annotations

import fcntl
import os
import shutil
import signal
import subprocess
import sys
import tempfile


class _Cancelled(BaseException):
    def __init__(self, signum: int) -> None:
        super().__init__(signum)
        self.signum = signum


def emit_stderr(lines: list[str]) -> None:
    try:
        for line in lines:
            print(line, file=sys.stderr)
        sys.stderr.flush()
    except OSError:
        pass


def main() -> int:
    output_dir, stage_out, dmg_name, zip_name, cancel_file, gate_fifo = sys.argv[1:7]
    rel_names = (
        "VetroHost.app",
        dmg_name,
        f"{dmg_name}.sha256",
        zip_name,
        f"{zip_name}.sha256",
    )
    deferred_signals = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)

    def _on_cancel(signum: int, _frame: object) -> None:
        raise _Cancelled(signum)

    for sig in deferred_signals:
        signal.signal(sig, _on_cancel)

    def _check_cancelled() -> None:
        if cancel_file and os.path.exists(cancel_file):
            raise _Cancelled(signal.SIGTERM)

    publish_tmp = ""
    keep_backup = False
    try:
        if gate_fifo:
            gate_fd = os.open(gate_fifo, os.O_RDONLY)
            try:
                token = os.read(gate_fd, 1)
            finally:
                os.close(gate_fd)
            if token != b"G":
                raise _Cancelled(signal.SIGTERM)
        _check_cancelled()
        prev_mk = signal.pthread_sigmask(signal.SIG_BLOCK, set(deferred_signals))
        try:
            publish_tmp = tempfile.mkdtemp(prefix=".vetro-publish.", dir=output_dir)
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, prev_mk)
        new_dir = os.path.join(publish_tmp, "new")
        backup_dir = os.path.join(publish_tmp, "prev")
        os.makedirs(new_dir)
        os.makedirs(backup_dir)
        subprocess.run(
            ["ditto", os.path.join(stage_out, "VetroHost.app"), os.path.join(new_dir, "VetroHost.app")],
            check=True,
        )
        for rel in rel_names[1:]:
            shutil.copy2(os.path.join(stage_out, rel), os.path.join(new_dir, rel))

        _check_cancelled()
        lock_fd = os.open(output_dir, os.O_RDONLY)
        lock_closed = False
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_EX)
            prev_mask = signal.pthread_sigmask(signal.SIG_BLOCK, set(deferred_signals))
            exit_code = 0
            cancelled_before_commit = False
            try:
                if cancel_file and os.path.exists(cancel_file):
                    cancelled_before_commit = True
                else:
                    try:
                        for rel in rel_names:
                            dst = os.path.join(output_dir, rel)
                            if os.path.lexists(dst):
                                os.rename(dst, os.path.join(backup_dir, rel))
                        for rel in rel_names:
                            os.rename(os.path.join(new_dir, rel), os.path.join(output_dir, rel))
                    except BaseException as exc:
                        messages: list[str] = []
                        for rel in reversed(rel_names):
                            src = os.path.join(new_dir, rel)
                            dst = os.path.join(output_dir, rel)
                            bak = os.path.join(backup_dir, rel)
                            if not os.path.lexists(src) and os.path.lexists(dst):
                                try:
                                    os.rename(dst, src)
                                except OSError as rollback_exc:
                                    keep_backup = True
                                    messages.append(f"Rollback failed to revert {dst}: {rollback_exc}")
                            if os.path.lexists(bak):
                                try:
                                    os.rename(bak, dst)
                                except OSError as rollback_exc:
                                    keep_backup = True
                                    messages.append(f"Rollback failed to restore {dst} from {bak}: {rollback_exc}")
                        if keep_backup:
                            messages.append(
                                f"Publish failed ({exc}); rollback incomplete. Backup preserved at {backup_dir}"
                            )
                        else:
                            messages.append(f"Publish failed ({exc}); previous outputs restored.")
                        emit_stderr(messages)
                        exit_code = 1
                if not keep_backup:
                    shutil.rmtree(publish_tmp, ignore_errors=True)
            finally:
                try:
                    fcntl.flock(lock_fd, fcntl.LOCK_UN)
                finally:
                    os.close(lock_fd)
                    lock_closed = True
                for sig in deferred_signals:
                    signal.signal(sig, signal.SIG_DFL)
                signal.pthread_sigmask(signal.SIG_SETMASK, prev_mask)
            if cancelled_before_commit:
                os.kill(os.getpid(), signal.SIGTERM)
                return 128 + signal.SIGTERM
            return exit_code
        finally:
            if not lock_closed:
                os.close(lock_fd)
    except _Cancelled as cancel:
        prev_clean = signal.pthread_sigmask(signal.SIG_BLOCK, set(deferred_signals))
        try:
            if not keep_backup and publish_tmp and os.path.exists(publish_tmp):
                shutil.rmtree(publish_tmp, ignore_errors=True)
            signal.signal(cancel.signum, signal.SIG_DFL)
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, prev_clean)
        os.kill(os.getpid(), cancel.signum)
        return 128 + cancel.signum
    finally:
        if not keep_backup and publish_tmp and os.path.exists(publish_tmp):
            shutil.rmtree(publish_tmp, ignore_errors=True)


sys.exit(main())
PY
PUB_PID=$!
trap 'handle_signal TERM' TERM
trap 'handle_signal INT' INT
trap 'handle_signal HUP' HUP
if [ -n "$PENDING_SIG" ]; then
  handle_signal "$PENDING_SIG"
fi
printf 'G' >&3
wait "$PUB_PID"
PUB_PID=""
exec 3>&-
echo "Packaged $DMG_PATH and $ZIP_PATH"
