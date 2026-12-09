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
  grep -Fq '### Run 1: Active control (60 minutes, screen on)' "$target" || return 1
  grep -Fq '### Run 2: Privacy lock (60 minutes, screen on, 30 minutes locked)' "$target" || return 1
  run1_body=$(awk '/^### Run 1:/{f=1;next} /^### |^## /{f=0} f' "$target")
  run2_body=$(awk '/^### Run 2:/{f=1;next} /^### |^## /{f=0} f' "$target")
  run1_steps=$(printf '%s\n' "$run1_body" | grep -c -E '^[0-9]+\. ' || true)
  run2_steps=$(printf '%s\n' "$run2_body" | grep -c -E '^[0-9]+\. ' || true)
  test "$run1_steps" -ge 5 || return 1
  test "$run2_steps" -ge 5 || return 1
  printf '%s\n' "$run1_body" | grep -Fq 'all 60 minutes' || return 1
  printf '%s\n' "$run1_body" | grep -Fq 'end battery percent' || return 1
  printf '%s\n' "$run2_body" | grep -Fq '30 minutes' || return 1
  printf '%s\n' "$run2_body" | grep -Fq 'end battery percent' || return 1
  grep -Fq '0 energy figures' "$target" || return 1
  grep -Fq 'Do not set numeric battery targets' "$target" || return 1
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

awk '/^## Runs$/{skip=1} /^## Baseline behavior notes$/{skip=0} !skip' "$DOC" > "$TMP_DIR/missing-runs.md"
if verify_energy_method_doc "$TMP_DIR/missing-runs.md"; then
  echo "Expected verify_energy_method_doc to reject stripped run sections" >&2
  exit 1
fi

awk '/^### Run 1:/{in1=1} /^### Run 2:/{in1=0} !(in1 && /^[6-9]\. |^1[0-9]\. /)' "$DOC" > "$TMP_DIR/truncated-run1.md"
if verify_energy_method_doc "$TMP_DIR/truncated-run1.md"; then
  echo "Expected verify_energy_method_doc to reject Run 1 without 60-minute interval and readout" >&2
  exit 1
fi

awk '/^### Run 2:/{skip=1} /^## Baseline behavior notes$/{skip=0} !skip' "$DOC" > "$TMP_DIR/missing-run2.md"
if verify_energy_method_doc "$TMP_DIR/missing-run2.md"; then
  echo "Expected verify_energy_method_doc to reject missing Run 2 section" >&2
  exit 1
fi

verify_energy_method_doc "$DOC"

echo "B16/S1 energy measurement method verified."
