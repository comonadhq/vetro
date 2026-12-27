#!/usr/bin/env bash
# Tests for app-path-filter.sh. Run from the repository root.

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

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q -b main
mkdir -p "$tmp/apps/website" "$tmp/Sources" "$tmp/docs/plans" "$tmp/.github/workflows"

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

out=$tmp/pr-website
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$base"
grep -qx 'app=false' "$out" || fail "website PR want app=false got $(cat "$out")"

echo code >"$tmp/Sources/code.swift"
git -C "$tmp" add Sources/code.swift
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm code
code=$(git -C "$tmp" rev-parse HEAD)

out=$tmp/push-code
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$site"
grep -qx 'app=true' "$out" || fail "code push want app=true got $(cat "$out")"

out=$tmp/pr-code
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$base"
grep -qx 'app=true' "$out" || fail "mixed PR want app=true got $(cat "$out")"

echo workflow >"$tmp/.github/workflows/ci.yml"
git -C "$tmp" add .github/workflows/ci.yml
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm workflow

out=$tmp/pr-workflow
run_from_event "$out" EVENT_NAME=pull_request BASE_SHA="$code"
grep -qx 'app=true' "$out" || fail "workflow PR want app=true got $(cat "$out")"

out=$tmp/missing
run_from_event "$out" EVENT_NAME=push BEFORE_SHA=0000000000000000000000000000000000000000
grep -qx 'app=true' "$out" || fail "missing before SHA want app=true got $(cat "$out")"

git -C "$tmp" checkout -q "$code"
out=$tmp/empty
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$code"
grep -qx 'app=true' "$out" || fail "empty diff want app=true got $(cat "$out")"

git -C "$tmp" mv Sources/code.swift apps/website/moved.swift
git -C "$tmp" -c user.email=t@example.com -c user.name=t commit -qm rename
out=$tmp/rename
run_from_event "$out" EVENT_NAME=push BEFORE_SHA="$code"
grep -qx 'app=true' "$out" || fail "rename out of Sources want app=true got $(cat "$out")"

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
stops=$(sed -n '/^  mac:/,$p' "$root/.github/workflows/ci.yml" | sed -n '/name: Install CLI tools/,$p' | grep -c -- '- name:')
goes_on=$(sed -n '/^  mac:/,$p' "$root/.github/workflows/ci.yml" | grep -c 'if: ${{ !cancelled()')
[ "$((stops - goes_on))" -eq 1 ] || fail "a failed check must not stop the next one"
# [control:ci-failed-test-film]
film=$(sed -n '/name: Upload the film of a failed VetroClient test/,/^$/p' "$root/.github/workflows/ci.yml")
grep -F -q "if: \${{ !cancelled() && steps.client-tests.outcome == 'failure' }}" <<<"$film" || fail "a failed phone test must keep its film"
result=$(sed -n 's/^ *path: \${{ runner.temp }}\///p' <<<"$film")
[ -n "$result" ] && grep -F -q -- "-resultBundlePath \"\$RUNNER_TEMP/$result\"" "$root/.github/workflows/ci.yml" || fail "the upload must name the result of the phone tests"
grep -F -q "rm -rf \"\$RUNNER_TEMP/ios-dd\" \"\$RUNNER_TEMP/$result\"" "$root/.github/workflows/ci.yml" || fail "the job must free the space of the result"
for workflow in ci.yml relay-perf.yml; do
  if grep -n '^  push:' "$root/.github/workflows/$workflow"; then
    fail "a push to main must not start the Mac jobs of $workflow"
  fi
done
grep -F -q "needs.changes.outputs.app != 'false'" "$root/.github/workflows/ci.yml" || fail "app jobs must run unless detection says app=false"

echo "app-path-filter tests passed"
