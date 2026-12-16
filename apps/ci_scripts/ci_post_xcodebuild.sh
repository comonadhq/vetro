#!/bin/sh
set -eu

if [ "${CI_XCODEBUILD_ACTION:-}" != "archive" ]; then
  exit 0
fi

if [ -z "${CI_ARCHIVE_PATH:-}" ] || [ ! -d "$CI_ARCHIVE_PATH" ]; then
  echo "Expected signed CI_ARCHIVE_PATH during archive action" >&2
  exit 1
fi

REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)}"
"$REPO_ROOT/scripts/verify-client-release-archive.sh" --signed-archive "$CI_ARCHIVE_PATH"
