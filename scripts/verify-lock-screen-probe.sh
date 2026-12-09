#!/bin/sh
# [control:probe-lock-screen-readonly]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

PROBE="$REPO_ROOT/scripts/probe-lock-screen.sh"
test -x "$PROBE"
sh -n "$PROBE"

if grep -nE '(as!|try!)' "$PROBE" >/dev/null 2>&1; then
  echo "Unexpected force cast or force try in probe-lock-screen.sh" >&2
  exit 1
fi

HELP_OUT=$("$PROBE" --help)
printf '%s\n' "$HELP_OUT" | grep -q -- '--observe-lock'
printf '%s\n' "$HELP_OUT" | grep -q -- '--post-single-a-when-locked'

if "$PROBE" --post-single-a-when-locked >/dev/null 2>&1; then
  echo "Expected --post-single-a-when-locked without --observe-lock to fail" >&2
  exit 1
fi

if "$PROBE" --invalid-option >/dev/null 2>&1; then
  echo "Expected unknown option to fail" >&2
  exit 1
fi

verify_probe_output() {
  out="$1"
  printf '%s\n' "$out" | grep -q '=== macOS & Session ===' || return 1
  printf '%s\n' "$out" | grep -q 'CGSSessionScreenIsLocked: false' || return 1
  printf '%s\n' "$out" | grep -q 'IsSecureEventInputEnabled: baseline=false afterEnable=true(status=0) afterDisable=false(status=0)' || return 1
  printf '%s\n' "$out" | grep -q 'dataProtectionKeychainAdd: OSStatus=-34018' || return 1
  printf '%s\n' "$out" | grep -q 'CoreHID.HIDVirtualDevice.init: nil' || return 1
  printf '%s\n' "$out" | grep -q 'IOHIDUserDeviceCreateWithProperties: nil' || return 1
  printf '%s\n' "$out" | grep -q '=== ScreenCaptureKit Positive Control ===' || return 1
  if printf '%s\n' "$out" | grep -q '^ScreenCaptureKitError:'; then
    return 1
  fi
  printf '%s\n' "$out" | grep -qE '^shareableDisplays: [1-9][0-9]*$' || return 1
  printf '%s\n' "$out" | grep -qE '^primaryDisplay: id=[0-9]+ [1-9][0-9]*x[1-9][0-9]*$' || return 1
  printf '%s\n' "$out" | grep -qE '^frames500ms: .* completeImg=[1-9][0-9]* inactive=false err=none$' || return 1
  printf '%s\n' "$out" | grep -q '=== Login Keychain Settings (read-only) ===' || return 1
}

NEGATIVE_SCK_ERROR=$(cat <<'EOF'
=== macOS & Session ===
CGSSessionScreenIsLocked: false
IsSecureEventInputEnabled: baseline=false afterEnable=true(status=0) afterDisable=false(status=0)
dataProtectionKeychainAdd: OSStatus=-34018 (errSecMissingEntitlement=-34018)
CoreHID.HIDVirtualDevice.init: nil
IOHIDUserDeviceCreateWithProperties: nil
=== ScreenCaptureKit Positive Control ===
ScreenCaptureKitError: Error Domain=com.apple.ScreenCaptureKit.SCStreamErrorDomain Code=-3801
=== Login Keychain Settings (read-only) ===
EOF
)
if verify_probe_output "$NEGATIVE_SCK_ERROR"; then
  echo "Expected verify_probe_output to reject ScreenCaptureKitError" >&2
  exit 1
fi

NEGATIVE_ZERO_FRAMES=$(cat <<'EOF'
=== macOS & Session ===
CGSSessionScreenIsLocked: false
IsSecureEventInputEnabled: baseline=false afterEnable=true(status=0) afterDisable=false(status=0)
dataProtectionKeychainAdd: OSStatus=-34018 (errSecMissingEntitlement=-34018)
CoreHID.HIDVirtualDevice.init: nil
IOHIDUserDeviceCreateWithProperties: nil
=== ScreenCaptureKit Positive Control ===
shareableDisplays: 1
primaryDisplay: id=1 1800x1169
frames500ms: idle=5 completeImg=0 inactive=false err=none
=== Login Keychain Settings (read-only) ===
EOF
)
if verify_probe_output "$NEGATIVE_ZERO_FRAMES"; then
  echo "Expected verify_probe_output to reject zero complete image frames" >&2
  exit 1
fi

OUT=$("$PROBE")
if ! verify_probe_output "$OUT"; then
  echo "Probe output failed verification; check Screen Recording permission and positive controls" >&2
  exit 1
fi

echo "B18/S2 Lock Screen probe script verified."
