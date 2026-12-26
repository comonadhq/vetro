#!/usr/bin/env bash
# Classify a push or pull request diff for the app workflows.
# Prints true when the Swift, macOS, iOS, Go, xcframework, and DMG jobs must run.
# Prints false only when every changed path is website, docs, or a record that no job reads.
# Empty or unknown diffs print true.

set -euo pipefail

is_website_only() {
  case "$1" in
    apps/website | apps/website/*) return 0 ;;
    docs | docs/*) return 0 ;;
    formal/Website*.tla | formal/Website*.cfg | formal/Site*.tla | formal/Site*.cfg) return 0 ;;
    .astack/matrix.json | .astack/proof/*.json) return 0 ;;
    *) return 1 ;;
  esac
}

classify() {
  local path saw=0 only=1
  while IFS= read -r path || [ -n "${path:-}" ]; do
    [ -z "$path" ] && continue
    saw=1
    if ! is_website_only "$path"; then
      only=0
      break
    fi
  done
  if [ "$saw" -eq 0 ] || [ "$only" -eq 0 ]; then
    printf '%s\n' true
  else
    printf '%s\n' false
  fi
}

collect_names() {
  local dest=$1
  if [ "${EVENT_NAME:-}" = "pull_request" ]; then
    if [ -z "${BASE_SHA:-}" ] || ! git cat-file -e "${BASE_SHA}^{commit}" 2>/dev/null; then
      return 1
    fi
    git -c core.quotePath=false diff --name-only --no-renames "$BASE_SHA" HEAD >"$dest" || return 1
    return 0
  fi
  if [ -z "${BEFORE_SHA:-}" ] || [ "$BEFORE_SHA" = "0000000000000000000000000000000000000000" ]; then
    return 1
  fi
  if ! git cat-file -e "${BEFORE_SHA}^{commit}" 2>/dev/null; then
    return 1
  fi
  git -c core.quotePath=false diff --name-only --no-renames "$BEFORE_SHA" HEAD >"$dest" || return 1
}

from_event() {
  local files app
  files=$(mktemp)
  if ! collect_names "$files"; then
    rm -f "$files"
    echo "Change list unavailable; running app jobs." >&2
    app=true
  else
    echo "Changed files:"
    cat "$files"
    app=$(classify <"$files")
    rm -f "$files"
  fi
  printf 'app=%s\n' "$app"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'app=%s\n' "$app" >>"$GITHUB_OUTPUT"
  fi
}

usage() {
  echo "usage: app-path-filter.sh classify | from-event" >&2
  exit 2
}

case "${1:-}" in
  classify) classify ;;
  from-event) from_event ;;
  *) usage ;;
esac
