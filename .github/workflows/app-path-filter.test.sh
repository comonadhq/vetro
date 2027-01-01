#!/usr/bin/env bash
# Tests for app-path-filter.sh and ci.yml invariants. Run from the repository root.

set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
filter="$root/.github/workflows/app-path-filter.sh"
cd "$root"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_app() {
  local want=$1
  shift
  local got
  if [ "$#" -eq 0 ]; then
    got=$(printf '' | "$filter" classify)
  else
    got=$(printf '%s\n' "$@" | "$filter" classify)
  fi
  if [ "$got" != "$want" ]; then
    fail "classify [$*] want $want got $got"
  fi
}

assert_scopes() {
  local want_app=$1 want_go=$2 want_pkg=$3 want_host=$4 want_client=$5 want_rel=$6
  shift 6
  local got want
  want=$(printf 'app=%s\ngo=%s\npackages=%s\nhost=%s\nclient=%s\nrelease_packaging=%s' \
    "$want_app" "$want_go" "$want_pkg" "$want_host" "$want_client" "$want_rel")
  if [ "$#" -eq 0 ]; then
    got=$(printf '' | "$filter" classify-scopes)
  else
    got=$(printf '%s\n' "$@" | "$filter" classify-scopes)
  fi
  if [ "$got" != "$want" ]; then
    fail "classify-scopes [$*] want:\n$want\ngot:\n$got"
  fi
}

assert_local_verified() {
  local want=$1
  shift
  local got
  got=$(env -i PATH="$PATH" "$@" "$filter" local-verified 2>/dev/null)
  if [ "$got" != "skip_heavy=$want" ]; then
    fail "local-verified [$*] want skip_heavy=$want got $got"
  fi
}

assert_app false \
  apps/website/src/app/page.tsx

# Pull request 96, plus the website copy model config.
assert_app false \
  apps/website/public/icons/icon-192.png \
  apps/website/src/lib/page-copy.ts \
  .astack/proof/website-landing-refresh.json \
  docs/plans/vetro-v1/index.md \
  docs/reference/website-mac-build-contract.md \
  formal/WebsiteCopyContract.tla \
  formal/WebsiteCopyContract.cfg

assert_app false \
  docs/adr/0001-noise-ikpsk2-crypto.md \
  docs/architecture.md \
  docs/self-building.md

assert_app false \
  .astack/proof/website-other.json

assert_app false \
  apps/website/src/lib/guides.ts \
  .astack/matrix.json \
  .astack/proof/ninth-stack.json \
  .astack/proof/site-guides.json \
  formal/SiteGuides.cfg \
  formal/SiteGuides.tla

assert_app true \
  Sources/CoreProtocol/Session.swift

assert_app true \
  Tests/NetworkAdaptersTests/TransportIntegrationCloudflaredTests.swift

assert_app true \
  apps/HostMac/State/HostSession.swift

assert_app true \
  apps/ClientApple/State/ClientSession.swift

assert_app true \
  Package.swift

assert_app true \
  Packages/VetroTailnet/go/go.mod

assert_app true \
  Packages/VetroTailnet/go/relay/perf_test.go

assert_app true \
  project.yml

assert_app true \
  Config/Base.xcconfig

assert_app true \
  Config/Package.resolved

assert_app true \
  scripts/build-tailnet-xcframework.sh

assert_app true \
  .github/workflows/ci.yml

assert_app true \
  .github/workflows/website.yml

assert_app true \
  .github/workflows/relay-perf.yml

assert_app true \
  .github/workflows/release-host-dmg.yml

assert_app true \
  .github/workflows/app-path-filter.sh

assert_app true \
  .swiftformat

assert_app true \
  .swiftlint.yml

assert_app true \
  formal/HostSession.tla

assert_app true \
  .astack/matrix.json \
  Sources/CoreProtocol/Session.swift

assert_app true \
  .astack/profile.json

assert_app true \
  README.md

assert_app true \
  apps/website/src/app/page.tsx \
  Sources/CoreProtocol/Session.swift

assert_app true

# Granular scope assertions: app go packages host client release_packaging
assert_scopes false false false false false false \
  apps/website/src/app/page.tsx \
  docs/reference/ci-checks-contract.md

assert_scopes true false false false false false \
  .swiftformat \
  .swiftlint.yml

assert_scopes true false false false true false \
  apps/ClientApple/State/ClientSession.swift \
  apps/ClientAppleTests/KeyboardHandleTests.swift

assert_scopes true false false true true false \
  apps/ClientApple/Dictation/SpeechDraft.swift

assert_scopes true false false true true false \
  apps/ClientApple/State/AskDraft.swift

assert_scopes true false false true true false \
  apps/ClientApple/FileDrop/ClientFileDropSender.swift

assert_scopes true false false true true false \
  apps/ClientAppleTests/SparseFile.swift

assert_scopes true false false false true false \
  apps/ClientApple/Localizable.xcstrings

assert_scopes true false false false true false \
  apps/ClientApple/Intents/VetroAppIntents.swift

assert_scopes true false false false true true \
  apps/ClientApple/VetroClientApp.swift

assert_scopes true false false false true true \
  apps/ClientApple/Widgets/PrivacyInfo.xcprivacy

assert_scopes true false false false true true \
  apps/ClientApple/UI/ClientLegalLinks.swift

assert_scopes true false false false true true \
  apps/ClientApple/UI/PersonalUpgradeSheetView.swift

assert_scopes true false false false true false \
  apps/ClientApple/ScreenFixtures/ClientScreen.swift

assert_scopes true false false false true false \
  apps/ClientApple/Sample/SampleDesktop.swift

assert_scopes true true false false true true \
  apps/ClientApple/Resources/ThirdPartyNotices.json

assert_scopes true false false true false false \
  apps/HostMac/State/HostSession.swift \
  apps/HostMacTests/HostSessionTests.swift \
  apps/HostKeeper/Main.swift \
  apps/HostAgentHook/Main.swift

assert_scopes true false false true false true \
  apps/HostMac/VetroHost.entitlements

assert_scopes true false false true false true \
  apps/HostMac/Security/SystemKeychainRecordBackend.swift

assert_scopes true true false true false true \
  apps/HostMac/Resources/ThirdPartyNotices.json

assert_scopes true false false true false true \
  scripts/package-host-dmg.sh \
  scripts/virtual-hid-probe/ProbePlan.swift

assert_scopes true false false false true true \
  apps/ci_scripts/ci_post_clone.sh \
  scripts/verify-client-release-archive.sh

assert_scopes true false false true true false \
  apps/Shared/SharedType.swift \
  apps/SharedTests/SharedTypeTests.swift

assert_scopes true false true true false false \
  Sources/InputEngine/EventInjector.swift \
  Tests/AccessibilityReaderTests/FakeMenus.swift \
  Packages/VetroLocalModel/Sources/LocalModel.swift

assert_scopes true false true true false true \
  Packages/VetroLocalModel/Package.swift

assert_scopes true false true true true false \
  Sources/CoreProtocol/Session.swift

assert_scopes true true true true true false \
  Packages/VetroTailnet/Sources/VetroTailnet/Tailnet.swift

assert_scopes true true true true true false \
  Packages/VetroTailnet/Sources/TailnetLive/Driver.swift

assert_scopes true true true true true true \
  Sources/NetworkAdapters/CloudflaredBinaryProvider.swift

assert_scopes true false true true true true \
  Sources/CoreProtocol/EntitlementMode.swift

assert_scopes true false true false false false \
  Tests/CoreProtocolTests/SessionTests.swift \
  Sources/VetroFuzz/main.swift \
  Packages/VetroTailnet/Tests/VetroTailnetTests/NodeTests.swift

assert_scopes true true true true true true \
  Packages/VetroTailnet/go/go.mod

assert_scopes true true true true true true \
  scripts/build-tailnet-xcframework.sh

assert_scopes true true true true true true \
  project.yml

assert_scopes true true true true true true \
  .github/workflows/ci.yml

assert_scopes true true true true true true

# local-verified authorization and current-head-commit binding assertions.
head_sha="d98cdea287a853bb955d5e78fdf473fe12b54f94"

assert_local_verified true \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=ci:local-verified \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified true \
  EVENT_NAME=pull_request EVENT_ACTION=opened EVENT_LABEL="" \
  ACTOR=Vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="other, vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=ci:local-verified \
  ACTOR=collaborator HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=opened EVENT_LABEL="" \
  ACTOR=collaborator HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=synchronize EVENT_LABEL="" \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=docs \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=reopened EVENT_LABEL="" \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=unlabeled EVENT_LABEL=ci:local-verified \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=false AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=ci:local-verified \
  ACTOR=vahaah HEAD_REPO=forkuser/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=ci:local-verified \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS=""

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=ci:local-verified \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="*"

assert_local_verified false \
  EVENT_NAME=schedule EVENT_ACTION="" EVENT_LABEL="" \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="$head_sha" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

assert_local_verified false \
  EVENT_NAME=pull_request EVENT_ACTION=labeled EVENT_LABEL=ci:local-verified \
  ACTOR=vahaah HEAD_REPO=comonadhq/vetro BASE_REPO=comonadhq/vetro HEAD_SHA="" \
  HAS_LOCAL_VERIFIED_LABEL=true AUTHORIZED_OWNERS="vahaah"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q -b main
mkdir -p "$tmp/apps/website" "$tmp/apps/HostMac" "$tmp/Sources/CoreProtocol" "$tmp/docs/plans" "$tmp/.github/workflows"

echo site >"$tmp/apps/website/a.txt"
git -C "$tmp" add apps/website/a.txt
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm base
base=$(git -C "$tmp" rev-parse HEAD)

echo site2 >"$tmp/apps/website/b.txt"
echo plan >"$tmp/docs/plans/index.md"
git -C "$tmp" add apps/website/b.txt docs/plans/index.md
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm website
site=$(git -C "$tmp" rev-parse HEAD)

run_from_event() {
  local out=$1
  shift
  (
    cd "$tmp"
    env "$@" GITHUB_OUTPUT="$out" "$filter" from-event >/dev/null
  )
}

out=$tmp/push-website
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$base"
grep -qx 'app=false' "$out" || fail "website push want app=false got $(cat "$out")"
grep -qx 'host=false' "$out" || fail "website push want host=false got $(cat "$out")"
grep -qx 'client=false' "$out" || fail "website push want client=false got $(cat "$out")"

out=$tmp/pr-website
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$base"
grep -qx 'app=false' "$out" || fail "website PR want app=false got $(cat "$out")"

echo host >"$tmp/apps/HostMac/main.swift"
git -C "$tmp" add apps/HostMac/main.swift
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm host
host_sha=$(git -C "$tmp" rev-parse HEAD)

out=$tmp/pr-host
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$site"
grep -qx 'app=true' "$out" || fail "host PR want app=true got $(cat "$out")"
grep -qx 'host=true' "$out" || fail "host PR want host=true got $(cat "$out")"
grep -qx 'client=false' "$out" || fail "host PR want client=false got $(cat "$out")"
grep -qx 'packages=false' "$out" || fail "host PR want packages=false got $(cat "$out")"
grep -qx 'go=false' "$out" || fail "host PR want go=false got $(cat "$out")"
grep -qx 'release_packaging=false' "$out" || fail "host PR want release_packaging=false got $(cat "$out")"

echo code >"$tmp/Sources/CoreProtocol/code.swift"
git -C "$tmp" add Sources/CoreProtocol/code.swift
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm code
code=$(git -C "$tmp" rev-parse HEAD)

out=$tmp/push-code
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$host_sha"
grep -qx 'app=true' "$out" || fail "code push want app=true got $(cat "$out")"
grep -qx 'packages=true' "$out" || fail "code push want packages=true got $(cat "$out")"
grep -qx 'host=true' "$out" || fail "code push want host=true got $(cat "$out")"
grep -qx 'client=true' "$out" || fail "code push want client=true got $(cat "$out")"
grep -qx 'go=false' "$out" || fail "code push want go=false got $(cat "$out")"

out=$tmp/pr-code
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$base"
grep -qx 'app=true' "$out" || fail "mixed PR want app=true got $(cat "$out")"

echo workflow >"$tmp/.github/workflows/ci.yml"
git -C "$tmp" add .github/workflows/ci.yml
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm workflow

out=$tmp/pr-workflow
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$code"
grep -qx 'app=true' "$out" || fail "workflow PR want app=true got $(cat "$out")"
grep -qx 'go=true' "$out" || fail "workflow PR want go=true got $(cat "$out")"
grep -qx 'release_packaging=true' "$out" || fail "workflow PR want release_packaging=true got $(cat "$out")"

out=$tmp/missing
run_from_event "$out" EVENT_NAME=push BEFORE_SHA=0000000000000000000000000000000000000000
grep -qx 'app=true' "$out" || fail "missing before SHA want app=true got $(cat "$out")"
grep -qx 'release_packaging=true' "$out" || fail "missing before SHA want release_packaging=true got $(cat "$out")"

git -C "$tmp" checkout -q "$code"
out=$tmp/empty
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$code"
grep -qx 'app=true' "$out" || fail "empty diff want app=true got $(cat "$out")"
grep -qx 'release_packaging=true' "$out" || fail "empty diff want release_packaging=true got $(cat "$out")"

git -C "$tmp" mv Sources/CoreProtocol/code.swift apps/website/moved.swift
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm rename
out=$tmp/rename
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$code"
grep -qx 'app=true' "$out" || fail "rename out of Sources want app=true got $(cat "$out")"
grep -qx 'packages=true' "$out" || fail "rename out of Sources want packages=true got $(cat "$out")"

if grep -n 'paths-ignore' "$root/.github/workflows/ci.yml"; then
  fail "ci.yml must not use paths-ignore"
fi
if grep -n 'paths-ignore' "$root/.github/workflows/relay-perf.yml"; then
  fail "relay-perf.yml must not use paths-ignore"
fi
if grep -n 'pull_request' "$root/.github/workflows/release-host-dmg.yml"; then
  fail "release-host-dmg.yml must not run on pull_request"
fi
grep -q 'tags:' "$root/.github/workflows/release-host-dmg.yml" || fail "release workflow lost its tag trigger"
grep -q 'workflow_dispatch:' "$root/.github/workflows/release-host-dmg.yml" || fail "release workflow lost workflow_dispatch"
grep -F -q 'apps/website/**' "$root/.github/workflows/website.yml" || fail "website workflow must still run for apps/website"
grep -F -q '.github/workflows/**' "$root/.github/workflows/website.yml" || fail "website workflow must run when workflows change"
grep -F -q 'Packages/VetroTailnet/go/relay/**' "$root/.github/workflows/relay-perf.yml" || fail "relay perf PR filter lost the relay tree"
grep -F -q '.github/workflows/relay-perf.yml' "$root/.github/workflows/relay-perf.yml" || fail "relay perf must run when its workflow changes"
grep -F -q 'needs: changes' "$root/.github/workflows/ci.yml" || fail "app jobs must depend on change detection"
# [control:ci-one-mac-at-a-time]
[ "$(grep -c 'runs-on: xcode-27' "$root/.github/workflows/ci.yml")" -eq 1 ] || fail "one job must hold all checks that need a Mac"
# Fail fast on Mac: no blanket !cancelled() step conditions may continue after a prior failure.
blanket=$(sed -n '/^  mac:/,$p' "$root/.github/workflows/ci.yml" | grep -cE '^[[:space:]]*if: \$\{\{ !cancelled\(\) \}\}$' || true)
[ "$blanket" -eq 0 ] || fail "mac steps must fail fast without blanket !cancelled() guards"
# [control:ci-failed-test-film]
film=$(sed -n '/name: Upload the film of a failed VetroClient test/,/^$/p' "$root/.github/workflows/ci.yml")
grep -F -q "if: \${{ !cancelled() && steps.client-tests.outcome == 'failure' }}" <<<"$film" || fail "a failed phone test must keep its film"
result=$(sed -n 's/^ *path: \${{ runner.temp }}\///p' <<<"$film")
[ -n "$result" ] && grep -F -q -- "-resultBundlePath \"\$RUNNER_TEMP/$result\"" "$root/.github/workflows/ci.yml" || fail "the upload must name the result of the phone tests"
cleanup=$(sed -n '/name: Free the space of the VetroClient build/,/^$/p' "$root/.github/workflows/ci.yml")
grep -F -q "if: \${{ always() && !cancelled() && steps.client-build.outcome != 'skipped' }}" <<<"$cleanup" || fail "the job must still free the client build folder after a failed test"
grep -F -q "rm -rf \"\$RUNNER_TEMP/ios-dd\" \"\$RUNNER_TEMP/$result\"" <<<"$cleanup" || fail "the job must free the space of the result"
# [control:ci-full-run]
for name in VETRO_FULL_TESTS TEST_RUNNER_VETRO_FULL_TESTS; do
  grep -F -q "      $name: \${{ github.event_name != 'pull_request' && '1' || '' }}" "$root/.github/workflows/ci.yml" ||
    fail "the run at night and a manual run must set $name"
done
# Go setup must also run for package-only diffs because VetroTailnetTests compiles the Go test control.
go_setup=$(sed -n '/name: Install Go/,/^$/p' "$root/.github/workflows/ci.yml")
grep -F -q "needs.changes.outputs.packages == 'true'" <<<"$go_setup" || fail "Install Go must run when packages scope is true"
# Linux fast checks and owner-bound ci:local-verified guard.
changes_block=$(sed -n '/^  changes:/,/^  mac:/p' "$root/.github/workflows/ci.yml")
grep -F -q './scripts/check-client-texts.py' <<<"$changes_block" || fail "changes job must run check-client-texts.py on Linux"
grep -F -q './scripts/check-store-listing.py' <<<"$changes_block" || fail "changes job must run check-store-listing.py on Linux"
grep -F -q 'github.event.sender.login' <<<"$changes_block" || fail "local-verified fast path must pass the event sender"
grep -F -q 'vars.CI_LOCAL_VERIFIED_OWNERS' <<<"$changes_block" || fail "local-verified fast path must require admin-configured owners"
grep -F -q 'github.event.pull_request.head.sha' <<<"$changes_block" || fail "local-verified fast path must pass the PR head commit SHA"
grep -F -q 'app-path-filter.sh local-verified' <<<"$changes_block" || fail "changes job must evaluate local-verified via app-path-filter.sh"
grep -F -q "needs.changes.outputs.skip_heavy != 'true'" "$root/.github/workflows/ci.yml" || fail "mac job must honor skip_heavy from changes"
grep -F -q "needs.changes.result != 'success'" "$root/.github/workflows/ci.yml" || fail "mac job must fail closed if changes fails"
grep -F -q 'actions/cache@v6' "$root/.github/workflows/ci.yml" || fail "mac job must cache SwiftPM packages"
for workflow in ci.yml relay-perf.yml; do
  if grep -n '^  push:' "$root/.github/workflows/$workflow"; then
    fail "a push to main must not start the Mac jobs of $workflow"
  fi
done
grep -F -q "needs.changes.outputs.app != 'false'" "$root/.github/workflows/ci.yml" || fail "app jobs must run unless detection says app=false"

echo "app-path-filter tests passed"
