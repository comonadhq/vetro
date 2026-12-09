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

OUT=$("$PROBE")
printf '%s\n' "$OUT" | grep -q '=== macOS & Session ==='
printf '%s\n' "$OUT" | grep -q 'CGSSessionScreenIsLocked: false'
printf '%s\n' "$OUT" | grep -q 'IsSecureEventInputEnabled: baseline=false afterEnable=true(status=0) afterDisable=false(status=0)'
printf '%s\n' "$OUT" | grep -q 'dataProtectionKeychainAdd: OSStatus=-34018'
printf '%s\n' "$OUT" | grep -q 'CoreHID.HIDVirtualDevice.init: nil'
printf '%s\n' "$OUT" | grep -q 'IOHIDUserDeviceCreateWithProperties: nil'
printf '%s\n' "$OUT" | grep -q '=== Login Keychain Settings (read-only) ==='

echo "B18/S2 Lock Screen probe script verified."
