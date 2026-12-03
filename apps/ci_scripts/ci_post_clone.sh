#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)}"
cd "$REPO_ROOT"

if [ -n "${CI_BUILD_NUMBER:-}" ]; then
  case "$CI_BUILD_NUMBER" in
    ''|*[!0-9]*|0*)
      echo "Invalid CI_BUILD_NUMBER: $CI_BUILD_NUMBER" >&2
      exit 1
      ;;
  esac
  printf 'CURRENT_PROJECT_VERSION = %s\n' "$CI_BUILD_NUMBER" > "$REPO_ROOT/Config/XcodeCloud.xcconfig"
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
fi

xcodegen generate --project apps

LOCKFILE_SRC="$REPO_ROOT/Config/Package.resolved"
if [ ! -f "$LOCKFILE_SRC" ]; then
  echo "Missing pinned SwiftPM lockfile: $LOCKFILE_SRC" >&2
  exit 1
fi

SWIFTPM_DIR="$REPO_ROOT/apps/Vetro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$SWIFTPM_DIR"
cp "$LOCKFILE_SRC" "$SWIFTPM_DIR/Package.resolved"
