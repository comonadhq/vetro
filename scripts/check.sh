#!/usr/bin/env bash
# Run the checks of a change on this Mac, and only the parts that the change touches.
#   scripts/check.sh quick [base]   the run before each merge, in less than 5 minutes
#   scripts/check.sh full           each test and each release check, before a release
# VETRO_JOBS   processor cores for a build (4)
# VETRO_LOCK   a program that runs a build alone when several worktrees build on this Mac
# VETRO_PHONE, VETRO_PHONE_UI, VETRO_PAD   simulator IDs; without them the newest ones
# The website has its own checks (.github/workflows/website.yml).
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

MODE=${1:-quick}
BASE=${2:-origin/main}
JOBS=${VETRO_JOBS:-4}
OUT=.build/check
case "$MODE" in quick | full) ;; *) sed -n '2,8p' "$0" >&2; exit 2 ;; esac
if [ "$MODE" = full ]; then
  export VETRO_FULL_TESTS=1 TEST_RUNNER_VETRO_FULL_TESTS=1
else
  unset VETRO_FULL_TESTS TEST_RUNNER_VETRO_FULL_TESTS
fi
mkdir -p "$OUT"
rm -f "$OUT"/*.log "$OUT/results"
: >"$OUT/results"

alone() {
  if [ -n "${VETRO_LOCK:-}" ]; then "$VETRO_LOCK" "$@"; else "$@"; fi
}

# A step whose name ends with tests or journeys fails when it ran no test.
step() {
  local name=$1 began=$SECONDS code
  shift
  "$@" >"$OUT/$name.log" 2>&1
  code=$?
  case "$name" in
    *tests | *journeys)
      if [ "$code" = 0 ] && ! grep -qE 'Test run with [1-9]|Executed [1-9]' "$OUT/$name.log"; then
        echo "error: this step ran no test" >>"$OUT/$name.log"
        code=65
      fi
      ;;
  esac
  printf '%s %s %s\n' "$code" "$((SECONDS - began))" "$name" >>"$OUT/results"
  return "$code"
}

files=
if [ "$MODE" = full ]; then
  scopes=$(printf '' | .github/workflows/app-path-filter.sh classify-scopes) || exit 1
else
  start=$(git merge-base "$BASE" HEAD) || { echo "No common commit with $BASE. Name another base." >&2; exit 1; }
  files=$(
    git -c core.quotePath=false diff --name-only --no-renames "$start"
    git -c core.quotePath=false ls-files --others --exclude-standard
  ) || exit 1
  [ -n "$files" ] || { echo "No change against $BASE."; exit 0; }
  scopes=$(printf '%s\n' "$files" | .github/workflows/app-path-filter.sh classify-scopes) || exit 1
fi
touches() { grep -qx "$1=true" <<<"$scopes"; }
changes() { [ "$MODE" = full ] || grep -q "^$1" <<<"$files"; }
echo "$MODE run, parts: $(sed -n 's/=true$//p' <<<"$scopes" | tr '\n' ' ')"

simulators() {
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if version and (int(version[1]), int(version[2])) >= (27, 2):
        found += [((int(version[1]), int(version[2])), d["state"] == "Booted", d["udid"])
                  for d in devices if sys.argv[1] in d["name"]]
newest = max(found)[0] if found else None
print("\n".join(d[2] for d in sorted(found, key=lambda d: not d[1]) if d[0] == newest))' "$1"
}

has_simulators() {
  [ -n "$phone" ] && [ -n "$pad" ] && return
  echo "error: this Mac has no iPhone and iPad simulator with iOS 27.2 or later"
  return 1
}

make_project() {
  local packages=apps/Vetro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
  xcodegen generate --project apps --quiet && mkdir -p "$packages" && cp Config/Package.resolved "$packages/"
}

build_app() {
  local scheme=$1 destination=$2 data=$3
  shift 3
  alone xcodebuild build-for-testing -project apps/Vetro.xcodeproj -scheme "$scheme" -destination "$destination" \
    COMPILER_INDEX_STORE_ENABLE=NO -jobs "$JOBS" -derivedDataPath "$data" -quiet "$@"
}

test_app() {
  local scheme=$1 destination=$2 data=$3
  shift 3
  xcodebuild test-without-building -project apps/Vetro.xcodeproj -scheme "$scheme" -destination "$destination" \
    -derivedDataPath "$data" -parallel-testing-enabled NO -collect-test-diagnostics never "$@"
}

test_phone() {
  local simulator=$1
  shift
  test_app VetroClient "platform=iOS Simulator,id=$simulator" .build/dd "$@"
}

go_checks() {
  local tags unformatted
  tags=$(tr -d '[:space:]' <Packages/VetroTailnet/go/build-tags) || return 1
  (
    cd Packages/VetroTailnet/go || exit 1
    unformatted=$(gofmt -l .) || exit 1
    [ -z "$unformatted" ] || { echo "error: gofmt needed for $unformatted"; exit 1; }
    go vet -tags "$tags" ./... && go test -tags "$tags" ./...
  )
}

# The suites from S to Z and the journeys take about as long as all other suites.
second_part() {
  grep -rhoE '^(final class|struct|enum) [S-Z][A-Za-z0-9]*Tests\b' apps/ClientAppleTests apps/SharedTests |
    sed 's/.* //' | sort -u
}

journeys() {
  step "$1" test_phone "$2" -only-testing:VetroClientUITests -skip-testing:VetroClientUITests/ScreenGalleryUITests
}

# The iPad journeys skip themselves on an iPhone, and the iPhone journeys skip themselves on an iPad.
phone_checks() {
  local suite only=() skip=()
  if [ -z "$phone_ui" ] || [ "$phone_ui" = "$phone" ]; then
    step phone-tests test_phone "$phone" -only-testing:VetroClientTests
    journeys phone-journeys "$phone"
    journeys pad-journeys "$pad"
    return
  fi
  for suite in $(second_part); do
    only+=("-only-testing:VetroClientTests/$suite")
    skip+=("-skip-testing:VetroClientTests/$suite")
  done
  {
    step phone-tests test_phone "$phone" -only-testing:VetroClientTests "${skip[@]}"
    journeys pad-journeys "$pad"
  } &
  step phone-s-to-z-tests test_phone "$phone_ui" "${only[@]}"
  journeys phone-journeys "$phone_ui"
  wait
}

PHONE_BUILD=(ARCHS=arm64 ONLY_ACTIVE_ARCH=YES)
SIMULATOR='generic/platform=iOS Simulator'
MAC='platform=macOS'
STRICT=(-Xswiftc -warnings-as-errors)

step format swiftformat --lint . &
step lint swiftlint lint --strict --quiet &
step texts ./scripts/check-client-texts.py &
step store-texts ./scripts/check-store-listing.py &
step path-filter .github/workflows/app-path-filter.test.sh &
if command -v astack >/dev/null 2>&1; then
  step plans astack check plan --all --strict &
  step decisions astack check adr --base "$BASE" &
  step controls astack check spec-drift .astack/matrix.json &
fi

if touches go; then
  step go-library ./scripts/build-tailnet-xcframework.test.sh
  step go-code go_checks
fi
if touches packages && step package-build alone swift build --build-tests -j "$JOBS" "${STRICT[@]}"; then
  if [ "$MODE" = full ]; then
    step package-tests swift test --skip-build --no-parallel "${STRICT[@]}"
  else
    step package-tests swift test --skip-build --parallel "${STRICT[@]}" &
  fi
fi
has_project=
if touches host || touches client; then
  step project make_project && has_project=1
fi
if [ -n "$has_project" ] && touches host && step mac-build build_app VetroHost "$MAC" .build/dd-mac; then
  step mac-tests test_app VetroHost "$MAC" .build/dd-mac &
fi
phone=${VETRO_PHONE:-} phone_ui=${VETRO_PHONE_UI:-} pad=${VETRO_PAD:-}
if [ -n "$has_project" ] && touches client; then
  phones=$(simulators iPhone)
  phone=${phone:-$(sed -n 1p <<<"$phones")}
  phone_ui=${phone_ui:-$(grep -vx -- "$phone" <<<"$phones" | sed -n 1p)}
  pad=${pad:-$(simulators iPad | sed -n 1p)}
  if step simulators has_simulators &&
    step phone-build build_app VetroClient "$SIMULATOR" .build/dd "${PHONE_BUILD[@]}"; then
    phone_checks &
  fi
fi
if changes Packages/VetroTailnet/; then
  step tailnet-tests alone swift test -j "$JOBS" --no-parallel --package-path Packages/VetroTailnet "${STRICT[@]}"
fi
if changes Packages/VetroLocalModel/; then
  step local-model-tests alone swift test -j "$JOBS" --no-parallel --package-path Packages/VetroLocalModel \
    "${STRICT[@]}"
fi
wait

if [ "$MODE" = full ]; then
  step fuzz alone swift run -c release -j "$JOBS" "${STRICT[@]}" VetroFuzz --iterations 25000 --seed 20261130
  step self-build-tests alone swift test -j "$JOBS" --no-parallel --scratch-path .build/self-built "${STRICT[@]}" \
    -Xswiftc -DVETRO_DISABLE_BILLING --filter SessionStateMachineTests
  step self-built-mac-build build_app VetroHostSelfHosted "$MAC" .build/dd-mac-self &&
    step self-built-mac-tests test_app VetroHostSelfHosted "$MAC" .build/dd-mac-self \
      -only-testing:VetroHostTests/VetroHostSmokeTests
  step self-built-phone-build build_app VetroClientSelfHosted "$SIMULATOR" .build/dd-self "${PHONE_BUILD[@]}" &&
    step self-built-phone-tests test_app VetroClientSelfHosted "platform=iOS Simulator,id=$phone" .build/dd-self \
      -only-testing:VetroClientTests/VetroClientSmokeTests \
      -only-testing:'VetroClientTests/ClientTierAndGroupsTests/selfBuiltModeUnlocksWithoutStoreKitCallsAndOmitsLinksInAppStoreUI()'
  step xcode-cloud ./scripts/verify-xcode-cloud-setup.sh
  step mac-package alone ./scripts/verify-host-dmg-packaging.sh
  step mac-profile ./scripts/verify-host-profile.sh
  step virtual-keyboard ./scripts/verify-virtual-hid-probe.sh
  step phone-archive alone ./scripts/verify-client-release-archive.sh
  step phone-languages alone ./scripts/check-client-localizations.sh
fi

echo
sort -k2,2nr "$OUT/results" | while read -r code seconds name; do
  tests=$(sed -nE 's/.*Test run with ([0-9]+) tests?.*/\1/p' "$OUT/$name.log" | awk '{ n += $1 } END { if (n) print n " tests" }')
  tests=${tests:-$(sed -nE 's/.*Executed ([1-9][0-9]* tests?(, with [0-9]+ tests? skipped)?).*/\1/p' "$OUT/$name.log" | tail -1)}
  if [ "$code" = 0 ]; then word=ok; else word=FAILED; fi
  printf '%-6s %4ss  %-24s %s\n' "$word" "$seconds" "$name" "$tests"
done
echo "total ${SECONDS}s"
if grep -qv '^0 ' "$OUT/results"; then
  grep -v '^0 ' "$OUT/results" | while read -r code seconds name; do
    printf '\n== %s, exit %s (%s)\n' "$name" "$code" "$OUT/$name.log"
    grep -E 'error:|recorded an issue|FAIL|^deny|^finding' "$OUT/$name.log" | grep -v ' started\.$' | sort -u | head -20
  done
  exit 1
fi
