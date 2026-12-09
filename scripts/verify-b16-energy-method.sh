#!/bin/sh
# [control:b16-energy-method-spec]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

DOC="$REPO_ROOT/docs/reference/b16-s1-energy-method.md"
test -f "$DOC"

verify_energy_method_doc() {
  target="$1"
  count=$(grep -c -E '^(Device|iOS|Transport|Duration|Brightness|Host content|Build|Readout)\. ' "$target" || true)
  test "$count" = 8 || return 1
  for field in "Device" "iOS" "Transport" "Duration" "Brightness" "Host content" "Build" "Readout"; do
    field_count=$(grep -c -E "^${field}\. " "$target" || true)
    test "$field_count" = 1 || return 1
  done
  grep -q '60 minutes' "$target" || return 1
  grep -q '30 minutes under the privacy lock' "$target" || return 1
  grep -q '0 energy figures' "$target" || return 1
  grep -q 'Do not set numeric battery targets' "$target" || return 1
}

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

grep -v '^Readout\. ' "$DOC" > "$TMP_DIR/missing-readout.md"
if verify_energy_method_doc "$TMP_DIR/missing-readout.md"; then
  echo "Expected verify_energy_method_doc to reject missing Readout field" >&2
  exit 1
fi

sed 's/^Readout\. /Device. /' "$DOC" > "$TMP_DIR/duplicate-device.md"
if verify_energy_method_doc "$TMP_DIR/duplicate-device.md"; then
  echo "Expected verify_energy_method_doc to reject duplicate Device field" >&2
  exit 1
fi

verify_energy_method_doc "$DOC"

if grep -rnE 'MetricKit|isBatteryMonitoringEnabled|batteryLevel|batteryState' apps/ClientApple/ >/dev/null 2>&1; then
  echo "Unexpected Client UI battery readout symbol before Step 2 baseline (B16 D17)" >&2
  exit 1
fi

if grep -rnE 'import (UIKit|MetricKit)' Sources/CryptoNoise/ Sources/CoreProtocol/ Sources/RateControl/ Sources/TransportCore/ >/dev/null 2>&1; then
  echo "Unexpected UIKit or MetricKit import in pure Swift package (ADR 0003 D1)" >&2
  exit 1
fi

echo "B16/S1 energy measurement method verified."
