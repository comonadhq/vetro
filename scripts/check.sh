#!/usr/bin/env bash
# Run the checks of a change on this Mac, and only the parts that the change touches.
#   scripts/check.sh quick [base]   the run before each merge, in less than 5 minutes
#   scripts/check.sh full           each test and each release check, before a release
#   scripts/check.sh approve        quick, and the release checks for a change of release files,
#                                   then mark the pushed commit on GitHub as tested
# VETRO_JOBS   processor cores for the builds (12)
# VETRO_LOCK   a program that lets one check run at a time when several worktrees share this Mac
# VETRO_PHONES, VETRO_PAD   simulator IDs; without them up to 4 iPhones and 1 iPad that run now
# The website has its own checks (.github/workflows/website.yml).
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1
if [ -n "${VETRO_LOCK:-}" ]; then
  lock=$VETRO_LOCK
  unset VETRO_LOCK
  exec "$lock" scripts/check.sh "$@"
fi
RUNS=.build/check.runs
mkdir -p .build
if [ -s "$RUNS/pid" ] && ! kill -0 "$(cat "$RUNS/pid")" 2>/dev/null; then rm -rf "$RUNS"; fi
if ! mkdir "$RUNS" 2>/dev/null; then
  echo "Another check runs in this folder." >&2
  exit 1
fi
echo "$$" >"$RUNS/pid"
trap 'rm -rf "$RUNS"' EXIT

MODE=${1:-quick}
APPROVES=
if [ "$MODE" = approve ]; then MODE=quick APPROVES=1; fi
BASE=${2:-origin/main}
JOBS=${VETRO_JOBS:-12}
OUT=.build/check
case "$MODE" in quick | full) ;; *) sed -n '2,10p' "$0" >&2; exit 2 ;; esac
if [ "$MODE" = full ]; then
  export VETRO_FULL_TESTS=1 TEST_RUNNER_VETRO_FULL_TESTS=1
else
  unset VETRO_FULL_TESTS TEST_RUNNER_VETRO_FULL_TESTS
fi
mkdir -p "$OUT"
rm -rf "$OUT"/*.log "$OUT/results" "$OUT"/data-*
: >"$OUT/results"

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

changes_library() {
  grep -qE '^(Packages/VetroTailnet/(go|headers)/|Packages/VetroTailnet/.*sha256$|scripts/build-tailnet)' <<<"$files"
}

TESTED=$(git rev-parse HEAD)
is_tested_on_github() {
  [ -z "$(git status --porcelain)" ] && [ "$(git rev-parse HEAD)" = "$TESTED" ] &&
    [ "$(gh pr view --json headRefOid --jq .headRefOid)" = "$TESTED" ]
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
if [ -n "$APPROVES" ]; then
  is_tested_on_github || { echo "Commit and push first, so that the tested code is the code of the pull request." >&2; exit 1; }
  if changes_library; then
    echo "Only GitHub can prove a change of the Go library. Push with no mark." >&2
    exit 1
  fi
fi
touches() { grep -qx "$1=true" <<<"$scopes"; }
echo "$MODE run, parts: $(sed -n 's/=true$//p' <<<"$scopes" | tr '\n' ' ')"

PHONE_BUILD=(ARCHS=arm64 ONLY_ACTIVE_ARCH=YES)
SIMULATOR='generic/platform=iOS Simulator'
MAC='platform=macOS'
STRICT=(-Xswiftc -warnings-as-errors)
SELF_BUILT_PLAN='selfBuiltModeUnlocksWithoutStoreKitCallsAndOmitsLinksInAppStoreUI()'
phones=()
[ -z "${VETRO_PHONES:-}" ] || read -ra phones <<<"$VETRO_PHONES"
pad=${VETRO_PAD:-}

simulators() {
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if version and (int(version[1]), int(version[2])) >= (27, 2):
        found += [((int(version[1]), int(version[2])), d["state"] == "Booted", d["udid"])
                  for d in devices if sys.argv[1] in d["name"] and "Duo" not in d["name"]]
newest = [d for d in found if d[0] == max(found)[0]]
running = [d[2] for d in newest if d[1]][:int(sys.argv[2])]
print("\n".join(running or [d[2] for d in newest[:1]]))' "$1" "$2"
}

find_simulators() {
  local line
  if [ "${#phones[@]}" = 0 ]; then
    while IFS= read -r line; do [ -z "$line" ] || phones+=("$line"); done < <(simulators iPhone 4)
  fi
  pad=${pad:-$(simulators iPad 1)}
  [ "${#phones[@]}" -gt 0 ] && [ -n "$pad" ] && return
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
  xcodebuild build-for-testing -project apps/Vetro.xcodeproj -scheme "$scheme" -destination "$destination" \
    COMPILER_INDEX_STORE_ENABLE=NO -jobs "$share" -derivedDataPath "$data" -quiet "$@"
}

# The ready test products need no look at the project and its packages.
test_app() {
  local scheme=$1 destination=$2 data=$3 products
  shift 3
  products=$(find "$data/Build/Products" -maxdepth 1 -name "${scheme}_*.xctestrun" -exec stat -f '%m %N' {} + |
    sort -rn | sed -n '1s/^[0-9]* //p')
  [ -n "$products" ] || { echo "error: $data has no test products of $scheme"; return 1; }
  xcodebuild test-without-building -xctestrun "$products" -destination "$destination" \
    -derivedDataPath "$OUT/data-$RANDOM$RANDOM" -parallel-testing-enabled NO -collect-test-diagnostics never "$@"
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

test_part() {
  local simulator=$1 chosen line arguments=()
  shift
  chosen=$(scripts/test-parts.py "$@") || return 1
  while IFS= read -r line; do arguments+=("$line"); done <<<"$chosen"
  test_phone "$simulator" "${arguments[@]}"
}

shop() { step phone-shop-tests test_phone "$1" -only-testing:VetroClientTests/ClientTierAndGroupsTests; }
units() { step "phone-$(($2 + 1))-of-$3-tests" test_part "$1" units "$2" "$3"; }
journeys() { step "phone-$(($2 + 1))-of-$3-journeys" test_part "$1" journeys "$2" "$3"; }

# The iPad journeys skip themselves on an iPhone, and the iPhone journeys skip themselves on an iPad.
# In the quick run, the last of several iPhones has the few journeys, and the others share the unit tests.
# In the full run, each iPhone has a part of both.
phone_checks() {
  local count=${#phones[@]} part
  step pad-journeys test_part "$pad" journeys 0 1 &
  if [ "$MODE" = full ] || [ "$count" = 1 ]; then
    shop "${phones[count - 1]}"
    for ((part = 0; part < count; part++)); do
      { units "${phones[part]}" "$part" "$count"; journeys "${phones[part]}" "$part" "$count"; } &
    done
  else
    for ((part = 0; part < count - 1; part++)); do units "${phones[part]}" "$part" "$((count - 1))" & done
    { shop "${phones[count - 1]}"; journeys "${phones[count - 1]}" 0 1; } &
  fi
  wait
}

phone_track() {
  step phone-build build_app VetroClient "$SIMULATOR" .build/dd "${PHONE_BUILD[@]}" && phone_checks
}

mac_track() {
  step mac-build build_app VetroHost "$MAC" .build/dd-mac && step mac-tests test_app VetroHost "$MAC" .build/dd-mac
}

package_track() {
  local way=--parallel
  [ "$MODE" = full ] && way=--no-parallel
  step package-build swift build --build-tests -j "$share" "${STRICT[@]}" &&
    step package-tests swift test --skip-build "$way" "${STRICT[@]}"
  step tailnet-tests swift test -j "$share" --no-parallel --package-path Packages/VetroTailnet "${STRICT[@]}"
  step local-model-tests swift test -j "$share" --no-parallel --package-path Packages/VetroLocalModel "${STRICT[@]}"
}

fuzz_track() {
  step fuzz swift run -c release -j "$share" --scratch-path .build/fuzz "${STRICT[@]}" \
    VetroFuzz --iterations 25000 --seed 20261130
}

go_track() {
  step go-library ./scripts/build-tailnet-xcframework.test.sh
  step go-library-sum ./scripts/build-tailnet-xcframework.sh --check
  step go-code go_checks
}

self_built() {
  step self-built-mac-build build_app VetroHostSelfHosted "$MAC" .build/dd-mac-self &&
    step self-built-mac-tests test_app VetroHostSelfHosted "$MAC" .build/dd-mac-self \
      -only-testing:VetroHostTests/VetroHostSmokeTests
  step self-built-phone-build build_app VetroClientSelfHosted "$SIMULATOR" .build/dd-self "${PHONE_BUILD[@]}" &&
    step self-built-phone-tests test_app VetroClientSelfHosted "platform=iOS Simulator,id=${phones[0]}" .build/dd-self \
      -only-testing:VetroClientTests/VetroClientSmokeTests \
      -only-testing:"VetroClientTests/ClientTierAndGroupsTests/$SELF_BUILT_PLAN"
}

small_release_checks() {
  step self-build-tests swift test -j "$share" --no-parallel --scratch-path .build/self-built "${STRICT[@]}" \
    -Xswiftc -DVETRO_DISABLE_BILLING --filter SessionStateMachineTests
  step mac-profile ./scripts/verify-host-profile.sh
  step virtual-keyboard ./scripts/verify-virtual-hid-probe.sh
}

archive_checks() {
  step phone-archive ./scripts/verify-client-release-archive.sh
  step phone-languages ./scripts/check-client-localizations.sh
}

release_checks() {
  step xcode-cloud ./scripts/verify-xcode-cloud-setup.sh
  small_release_checks &
  self_built &
  archive_checks &
  step mac-package ./scripts/verify-host-dmg-packaging.sh
  wait
}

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

tracks=0
for part in packages host client; do
  if touches "$part"; then tracks=$((tracks + 1)); fi
done
share=$((JOBS / (tracks > 0 ? tracks : 1)))
if [ -n "$files" ] && changes_library; then step go-library-build ./scripts/build-tailnet-xcframework.sh; fi
if touches go; then go_track & fi
if touches packages; then package_track & fuzz_track & fi
if { touches host || touches client; } && step project make_project; then
  export VETRO_HAS_PROJECT=1
  if touches client && step simulators find_simulators; then phone_track & fi
  if touches host; then mac_track & fi
fi
wait
if [ "$MODE" = full ] || { [ -n "$APPROVES" ] && touches release_packaging; }; then
  if [ "${#phones[@]}" -gt 0 ] || step simulators find_simulators; then release_checks; fi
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
    grep -E 'error:|recorded an issue|FAIL|^deny|^finding' "$OUT/$name.log" |
      grep -vE ' started\.$|^[0-9-]+ [0-9:.+]+ Vetro|TEST EXECUTE' | cut -c1-300 | sort -u | head -20
  done
  exit 1
fi
if [ -n "$APPROVES" ]; then
  is_tested_on_github || { echo "The code changed during the run, so GitHub gets no mark." >&2; exit 1; }
  gh pr edit --remove-label "ci:local-verified" >/dev/null && gh pr edit --add-label "ci:local-verified" >/dev/null &&
    echo "GitHub knows that ${TESTED:0:9} passed here."
fi
