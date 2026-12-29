#!/bin/bash
# Runs whole spoken-style tasks on a small sample window with the real Accessibility port.
# The test takes the place of the person at each approval. It touches only the sample window.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
WORK=$(mktemp -d /tmp/vetro-ask-tasks.XXXXXX)
APP=
trap '[ -z "$APP" ] || kill "$APP" 2>/dev/null || true; rm -rf "$WORK"' EXIT
swiftc -swift-version 6 -o "$WORK/fixture" scripts/ask-fixture/Fixture.swift
"$WORK/fixture" > "$WORK/pid" &
APP=$!
for _ in $(seq 1 50); do
  [ -s "$WORK/pid" ] && break
  sleep 0.1
done
VETRO_ASK_FIXTURE=$(cat "$WORK/pid") swift test "$@" --filter LiveTaskReport
