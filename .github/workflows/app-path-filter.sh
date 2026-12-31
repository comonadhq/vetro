#!/usr/bin/env bash
# Classify a push or pull request diff for the app workflows and evaluate ci:local-verified.
# `classify` prints true when the Mac job must run, or false for website/docs/records only.
# `classify-scopes` prints six key=value lines: app, go, packages, host, client, release_packaging.
# `local-verified` prints skip_heavy=true only for an authorized owner labeling/opening the current same-repo PR head.
# Empty or unknown diffs fail closed with every scope set to true.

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

classify_path() {
  if is_website_only "$1"; then
    return 0
  fi

  app=true
  case "$1" in
    .swiftformat | .swiftlint.yml)
      ;;

    Sources/CoreProtocol/EntitlementMode.swift)
      packages=true
      host=true
      client=true
      release_packaging=true
      ;;

    Sources/NetworkAdapters/CloudflaredBinaryProvider.swift)
      go=true
      packages=true
      host=true
      client=true
      release_packaging=true
      ;;

    Sources/CoreProtocol/* | Sources/CryptoNoise/* | Sources/RateControl/* | \
    Sources/TransportCore/* | Sources/NetworkAdapters/*)
      packages=true
      host=true
      client=true
      ;;

    Sources/AccessibilityReader/* | Sources/AgentHook/* | Sources/AskEngine/* | \
    Sources/AskModelApple/* | Sources/CapturePipeline/* | Sources/Commander/* | \
    Sources/InputEngine/* | Sources/VirtualDisplayRuntime/* | Sources/VirtualDisplaySPI/*)
      packages=true
      host=true
      ;;

    Sources/VetroFuzz/* | Sources/VetroDisplayProbe/*)
      packages=true
      ;;

    Tests/AccessibilityReaderTests/* | Tests/AgentHookTests/*)
      packages=true
      host=true
      ;;

    Tests/*)
      packages=true
      ;;

    Packages/VetroLocalModel/Package.swift)
      packages=true
      host=true
      release_packaging=true
      ;;

    Packages/VetroLocalModel/*)
      packages=true
      host=true
      ;;

    Packages/VetroTailnet/go/* | Packages/VetroTailnet/headers/* | \
    Packages/VetroTailnet/VetroTailnetGo.xcframework.sha256)
      go=true
      packages=true
      host=true
      client=true
      release_packaging=true
      ;;

    Packages/VetroTailnet/Sources/*)
      go=true
      packages=true
      host=true
      client=true
      ;;

    Packages/VetroTailnet/Package.swift)
      packages=true
      host=true
      client=true
      ;;

    Packages/VetroTailnet/Tests/*)
      packages=true
      ;;

    apps/ClientApple/Dictation/* | \
    apps/ClientApple/State/AskDraft.swift | \
    apps/ClientApple/UI/Commands/MenuShortcutLegend.swift | \
    apps/ClientApple/FileDrop/ClientFileDropSender.swift | \
    apps/ClientApple/FileDrop/ClientFileTransferProgress.swift | \
    apps/ClientApple/FileDrop/TransferSpeed.swift | \
    apps/ClientAppleTests/SparseFile.swift)
      host=true
      client=true
      ;;

    apps/ClientApple/Resources/ThirdPartyNotices.json)
      go=true
      client=true
      release_packaging=true
      ;;

    apps/ClientApple/Info.plist | apps/ClientApple/PrivacyInfo.xcprivacy | \
    apps/ClientApple/*.entitlements | apps/ClientApple/*.xcstrings | \
    apps/ClientApple/VetroClientApp.swift | \
    apps/ClientApple/UI/ClientLegalLinks.swift | \
    apps/ClientApple/UI/PersonalUpgradeSheetView.swift | \
    apps/ClientApple/UI/Settings/PlanSettingsView.swift | \
    apps/ClientApple/UI/Settings/ThirdPartyNotices.swift | \
    apps/ClientApple/ScreenFixtures/* | \
    apps/ClientApple/Sample/* | \
    apps/ClientApple/Intents/* | apps/ClientApple/Widgets/* | apps/ClientApple/WidgetShared/*)
      client=true
      release_packaging=true
      ;;

    apps/ClientApple/* | apps/ClientAppleTests/* | apps/ClientAppleUITests/*)
      client=true
      ;;

    apps/HostMac/Resources/ThirdPartyNotices.json)
      go=true
      host=true
      release_packaging=true
      ;;

    apps/HostMac/Info.plist | apps/HostMac/VetroHost.entitlements | \
    apps/HostMac/Security/SystemKeychainRecordBackend.swift | \
    apps/HostKeeper/Info.plist)
      host=true
      release_packaging=true
      ;;

    apps/HostMac/* | apps/HostMacTests/* | apps/HostKeeper/* | apps/HostAgentHook/*)
      host=true
      ;;

    apps/Shared/* | apps/SharedTests/*)
      host=true
      client=true
      ;;

    apps/ci_scripts/*)
      client=true
      release_packaging=true
      ;;

    scripts/build-tailnet-xcframework.sh | scripts/build-tailnet-xcframework.test.sh)
      go=true
      packages=true
      host=true
      client=true
      release_packaging=true
      ;;

    scripts/package-host-dmg.sh | scripts/package-host-notices.py | \
    scripts/parse-release-version.sh | scripts/generate-host-appcast.sh | \
    scripts/publish-host-appcast-branch.sh | scripts/generate-homebrew-cask.sh | \
    scripts/host-release-notes.json | scripts/verify-host-dmg-packaging.sh | \
    scripts/verify-host-profile.sh | scripts/check-host-profile.py | \
    scripts/check-host-launch.sh | scripts/signing_fixture.py | \
    scripts/verify-virtual-hid-probe.sh | scripts/probe-virtual-hid.sh | \
    scripts/virtual-hid-probe/*)
      host=true
      release_packaging=true
      ;;

    scripts/verify-client-release-archive.sh | scripts/verify-xcode-cloud-setup.sh | \
    scripts/check-client-texts.py | scripts/check-client-localizations.sh)
      client=true
      release_packaging=true
      ;;

    *)
      go=true
      packages=true
      host=true
      client=true
      release_packaging=true
      ;;
  esac
}

classify_scopes() {
  local path saw=0
  local app=false go=false packages=false host=false client=false release_packaging=false
  while IFS= read -r path || [ -n "${path:-}" ]; do
    [ -z "$path" ] && continue
    saw=1
    classify_path "$path"
  done
  if [ "$saw" -eq 0 ]; then
    app=true
    go=true
    packages=true
    host=true
    client=true
    release_packaging=true
  fi
  printf 'app=%s\n' "$app"
  printf 'go=%s\n' "$go"
  printf 'packages=%s\n' "$packages"
  printf 'host=%s\n' "$host"
  printf 'client=%s\n' "$client"
  printf 'release_packaging=%s\n' "$release_packaging"
}

classify() {
  local scopes
  scopes=$(classify_scopes)
  sed -n 's/^app=//p' <<<"$scopes"
}

is_commit_sha() {
  case "$1" in
    *[!0-9a-fA-F]* | '') return 1 ;;
  esac
  [ "${#1}" -eq 40 ]
}

is_authorized_owner() {
  local actor_lc entry trimmed
  [ -n "$1" ] && [ -n "$2" ] || return 1
  actor_lc=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  while IFS= read -r entry || [ -n "${entry:-}" ]; do
    trimmed=$(printf '%s' "$entry" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
    if [ -n "$trimmed" ] && [ "$trimmed" = "$actor_lc" ]; then
      return 0
    fi
  done < <(printf '%s\n' "$2" | tr ',' '\n')
  return 1
}

local_verified() {
  local skip_heavy=false
  if [ "${EVENT_NAME:-}" = "pull_request" ] &&
     [ -n "${HEAD_REPO:-}" ] &&
     [ "${HEAD_REPO:-}" = "${BASE_REPO:-}" ] &&
     is_commit_sha "${HEAD_SHA:-}" &&
     [ "${HAS_LOCAL_VERIFIED_LABEL:-}" = "true" ] &&
     is_authorized_owner "${ACTOR:-}" "${AUTHORIZED_OWNERS:-}"; then
    case "${EVENT_ACTION:-}" in
      opened)
        skip_heavy=true
        ;;
      labeled)
        if [ "${EVENT_LABEL:-}" = "ci:local-verified" ]; then
          skip_heavy=true
        fi
        ;;
    esac
  fi
  if [ "$skip_heavy" = "true" ]; then
    echo "ci:local-verified authorized by ${ACTOR} for ${HEAD_SHA}; skipping Mac checks." >&2
  fi
  printf 'skip_heavy=%s\n' "$skip_heavy"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'skip_heavy=%s\n' "$skip_heavy" >>"$GITHUB_OUTPUT"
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
  local files scopes
  files=$(mktemp)
  if ! collect_names "$files"; then
    rm -f "$files"
    echo "Change list unavailable; running all app scopes." >&2
    scopes=$(printf '' | classify_scopes)
  else
    echo "Changed files:"
    cat "$files"
    scopes=$(classify_scopes <"$files")
    rm -f "$files"
  fi
  printf '%s\n' "$scopes"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s\n' "$scopes" >>"$GITHUB_OUTPUT"
  fi
}

usage() {
  echo "usage: app-path-filter.sh classify | classify-scopes | local-verified | from-event" >&2
  exit 2
}

case "${1:-}" in
  classify) classify ;;
  classify-scopes) classify_scopes ;;
  local-verified) local_verified ;;
  from-event) from_event ;;
  *) usage ;;
esac
