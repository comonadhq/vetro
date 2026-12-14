#!/usr/bin/env bash
# [control:client-release-archive]
# [control:client-release-audit-isolation]
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
cd "$REPO_ROOT"

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-client-archive-verify.XXXXXX")
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

audit_archive_app() {
  local app_dir=$1
  local expected_notices=$2
  local check_legal_links=${3:-0}
  local dsym_binary=${4:-}

  python3 - "$app_dir" "$expected_notices" "$check_legal_links" "$dsym_binary" <<'PY'
import json, os, plistlib, re, subprocess, sys

app_dir, expected_notices, check_legal_links, dsym_binary = sys.argv[1:5]
info_path = os.path.join(app_dir, "Info.plist")
privacy_path = os.path.join(app_dir, "PrivacyInfo.xcprivacy")
notices_path = os.path.join(app_dir, "ThirdPartyNotices.json")
binary_path = os.path.join(app_dir, "VetroClient")

for required in (info_path, privacy_path, notices_path, binary_path):
    if not os.path.isfile(required):
        sys.exit(f"missing archived bundle file: {required}")

with open(info_path, "rb") as f:
    info = plistlib.load(f)
if info.get("CFBundleIdentifier") != "uk.co.comonad.vetro.client":
    sys.exit(f"unexpected CFBundleIdentifier: {info.get('CFBundleIdentifier')}")
if info.get("CFBundleDisplayName") != "Vetro":
    sys.exit(f"unexpected CFBundleDisplayName: {info.get('CFBundleDisplayName')}")
if info.get("CFBundleShortVersionString") != "1.0":
    sys.exit(f"unexpected CFBundleShortVersionString: {info.get('CFBundleShortVersionString')}")
if info.get("ITSAppUsesNonExemptEncryption") is not False:
    sys.exit(f"unexpected ITSAppUsesNonExemptEncryption: {info.get('ITSAppUsesNonExemptEncryption')}")

subprocess.run(["plutil", "-lint", privacy_path], check=True, stdout=subprocess.DEVNULL)
with open(privacy_path, "rb") as f:
    privacy = plistlib.load(f)

expected_privacy = {
    "NSPrivacyTracking": False,
    "NSPrivacyTrackingDomains": [],
    "NSPrivacyCollectedDataTypes": [
        {
            "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeDeviceID",
            "NSPrivacyCollectedDataTypeLinked": True,
            "NSPrivacyCollectedDataTypeTracking": False,
            "NSPrivacyCollectedDataTypePurposes": [
                "NSPrivacyCollectedDataTypePurposeAppFunctionality"
            ],
        },
        {
            "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeUserID",
            "NSPrivacyCollectedDataTypeLinked": True,
            "NSPrivacyCollectedDataTypeTracking": False,
            "NSPrivacyCollectedDataTypePurposes": [
                "NSPrivacyCollectedDataTypePurposeAppFunctionality"
            ],
        },
    ],
    "NSPrivacyAccessedAPITypes": [
        {
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
            "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
        },
        {
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryFileTimestamp",
            "NSPrivacyAccessedAPITypeReasons": ["C617.1", "3B52.1"],
        },
        {
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategorySystemBootTime",
            "NSPrivacyAccessedAPITypeReasons": ["35F9.1"],
        },
    ],
}
def strict_plist_equal(lhs, rhs):
    if type(lhs) is not type(rhs):
        return False
    if isinstance(lhs, dict):
        return lhs.keys() == rhs.keys() and all(strict_plist_equal(lhs[k], rhs[k]) for k in lhs)
    if isinstance(lhs, list):
        return len(lhs) == len(rhs) and all(strict_plist_equal(a, b) for a, b in zip(lhs, rhs))
    return lhs == rhs

if not strict_plist_equal(privacy, expected_privacy):
    sys.exit(f"PrivacyInfo.xcprivacy mismatch: {privacy}")

with open(notices_path, "rb") as f1, open(expected_notices, "rb") as f2:
    if f1.read() != f2.read():
        sys.exit("archived ThirdPartyNotices.json differs from repository resource")
with open(notices_path, encoding="utf-8") as f:
    notices = json.load(f)
if any(e["id"] == "github.com/tailscale/web-client-prebuilt" for e in notices["entries"]):
    sys.exit("archived ThirdPartyNotices.json must not include unlinked web-client-prebuilt")

nm_symbols = subprocess.check_output(["nm", "-u", binary_path], text=True)
binary_all_symbols = subprocess.check_output(["nm", binary_path], text=True)
methname_out = subprocess.check_output(
    ["otool", "-v", "-s", "__TEXT", "__objc_methname", binary_path],
    text=True,
)
objc_selectors = []
for raw_line in methname_out.splitlines():
    match = re.match(r"^[0-9a-fA-F]+\s+(.+)$", raw_line)
    if match:
        selector = match.group(1).strip()
        if selector:
            objc_selectors.append(selector)
if not objc_selectors:
    sys.exit(f"no Objective-C selectors found in __TEXT,__objc_methname of {binary_path}")

strings_out = subprocess.check_output(["strings", "-", binary_path], text=True, errors="ignore")
for forbidden_asset in ("Inter.var.latin", "web-client-prebuilt"):
    if forbidden_asset in strings_out:
        sys.exit(f"archived binary still embeds forbidden web client asset: {forbidden_asset}")

dsym_symbols = ""
dsym_strings = ""
if check_legal_links == "1":
    if not dsym_binary or not os.path.isfile(dsym_binary):
        sys.exit(f"missing archived Release dSYM binary: {dsym_binary}")
    dsym_symbols = subprocess.check_output(["nm", dsym_binary], text=True)
    dsym_strings = subprocess.check_output(["strings", "-", dsym_binary], text=True, errors="ignore")
    dsym_corpus = dsym_symbols + "\n" + dsym_strings
    for expected_dsym_symbol in ("ClientAppBootstrap", "ThirdPartyNoticeCatalog"):
        if expected_dsym_symbol not in dsym_corpus:
            sys.exit(f"missing expected Release dSYM positive control symbol: {expected_dsym_symbol}")

if check_legal_links == "1":
    required_legal_markers = (
        "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/",
        "https://vetro.comonad.co.uk/privacy",
        "legal.termsOfUse",
        "legal.privacyPolicy",
        "upgrade.plansSection",
    )
    for marker in required_legal_markers:
        if marker not in strings_out:
            sys.exit(f"missing required Release legal link marker: {marker}")

    isolation_corpus = "\n".join((strings_out, binary_all_symbols, dsym_strings, dsym_symbols))
    binary_and_symbol_corpus = "\n".join((strings_out, binary_all_symbols, dsym_symbols))
    isolation_errors = []

    forbidden_debug_markers = (
        "vetro.uiTest.lastOpenedURL",
        "--vetro-ui-test-capture-urls",
        "--vetro-ui-test-upgrade-offline",
        "--vetro-ui-test-privacy-snapshot",
        "--vetro-ui-test-lock-disabled",
        "--vetro-ui-test-cold-launch-locked",
        "--vetro-ui-test-screen",
    )
    for marker in forbidden_debug_markers:
        if marker in binary_and_symbol_corpus:
            isolation_errors.append(f"archived Release binary embeds forbidden DEBUG test marker: {marker}")

    forbidden_audit_markers = (
        "ThirdPartyNoticeAudit",
        "ThirdPartyNoticeViolation",
        "ParsedGoMod",
        "SwiftPackageGraph",
    )
    for marker in forbidden_audit_markers:
        if marker in isolation_corpus:
            isolation_errors.append(f"archived Release artifact embeds forbidden notice audit symbol: {marker}")

    forbidden_bootstrap_markers = (
        "isRunningUnderTests",
        "makeInMemoryStore",
        "XCTestConfigurationFilePath",
        "XCTestBundlePath",
        "XCTestSessionIdentifier",
    )
    for marker in forbidden_bootstrap_markers:
        if marker in isolation_corpus:
            isolation_errors.append(f"archived Release artifact embeds forbidden test-only bootstrap symbol: {marker}")

    forbidden_self_build_markers = (
        "VETRO_DISABLE_BILLING",
        "self-building",
        "Self-built client ready",
        "Self-built binary with billing disabled",
        "sparkle-project",
        "homebrew",
    )
    for marker in forbidden_self_build_markers:
        if marker in binary_and_symbol_corpus:
            isolation_errors.append(f"archived Release artifact embeds forbidden self-build token: {marker}")

    if isolation_errors:
        sys.exit("\n".join(isolation_errors))

forbidden_api_re = re.compile(
    r"(^|[^A-Za-z0-9_])("
    r"_?(?:f?statv?fs|f?getattrlist(?:at)?)(?:\$[A-Za-z0-9_]+)?|"
    r"(?:_?objc_msgSend\$)?activeInputModes|"
    r"(?:_?NSURL)?volumeAvailableCapacity(?:ForImportantUsage|ForOpportunisticUsage)?(?:Key)?|"
    r"(?:_?NSURL)?volumeTotalCapacity(?:Key)?|"
    r"(?:_?NSFile)?system(?:Free)?Size"
    r")($|[^A-Za-z0-9_])",
    re.IGNORECASE,
)
for symbol in nm_symbols.splitlines() + objc_selectors:
    if forbidden_api_re.search(symbol):
        sys.exit(f"undeclared required-reason API symbol found in VetroClient archive: {symbol}")

required_markers = ("NSUserDefaults", "_stat", "_mach_absolute_time")
for marker in required_markers:
    if marker not in nm_symbols:
        sys.exit(f"expected declared required-reason API symbol missing from audit input: {marker}")
PY
}

verify_negative_controls() {
  local synthetic_app="$TMP_ROOT/synthetic.app"
  mkdir -p "$synthetic_app"
  cp "$REPO_ROOT/apps/ClientApple/PrivacyInfo.xcprivacy" "$synthetic_app/PrivacyInfo.xcprivacy"
  cp "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" "$synthetic_app/ThirdPartyNotices.json"
  python3 - "$synthetic_app/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({
        "CFBundleIdentifier": "uk.co.comonad.vetro.client",
        "CFBundleDisplayName": "Vetro",
        "CFBundleShortVersionString": "1.0",
        "ITSAppUsesNonExemptEncryption": False,
    }, f)
PY

  cat > "$TMP_ROOT/statfs_probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <sys/mount.h>
#import <sys/stat.h>
int main(void) {
    struct stat st;
    struct statfs sf;
    (void)[NSUserDefaults standardUserDefaults];
    (void)stat("/", &st);
    (void)statfs("/", &sf);
    return (int)mach_absolute_time();
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -fobjc-arc -framework Foundation "$TMP_ROOT/statfs_probe.m" -o "$synthetic_app/VetroClient"
  local statfs_err=""
  if statfs_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 2>&1); then
    echo "Expected undeclared _statfs symbol negative control to fail" >&2
    exit 1
  fi
  if [[ "$statfs_err" != *"undeclared required-reason API symbol"* ]] || [[ "$statfs_err" != *"statfs"* ]]; then
    echo "Expected undeclared statfs API symbol error, got: $statfs_err" >&2
    exit 1
  fi

  cat > "$TMP_ROOT/keyboard_probe.m" <<'OBJC'
#import <UIKit/UIKit.h>
#import <mach/mach_time.h>
#import <sys/stat.h>
int main(void) {
    struct stat st;
    (void)[NSUserDefaults standardUserDefaults];
    (void)stat("/", &st);
    (void)[UITextInputMode activeInputModes];
    return (int)mach_absolute_time();
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -fobjc-arc -framework UIKit -framework Foundation "$TMP_ROOT/keyboard_probe.m" -o "$synthetic_app/VetroClient"
  local keyboard_err=""
  if keyboard_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 2>&1); then
    echo "Expected undeclared activeInputModes ObjC selector negative control to fail" >&2
    exit 1
  fi
  if [[ "$keyboard_err" != *"undeclared required-reason API symbol"* ]] || [[ "$keyboard_err" != *"activeInputModes"* ]]; then
    echo "Expected undeclared activeInputModes API error, got: $keyboard_err" >&2
    exit 1
  fi

  cat > "$TMP_ROOT/clean_probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <sys/stat.h>
int main(void) {
    struct stat st;
    (void)[NSUserDefaults standardUserDefaults];
    (void)stat("/", &st);
    return (int)mach_absolute_time();
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -fobjc-arc -framework Foundation "$TMP_ROOT/clean_probe.m" -o "$synthetic_app/VetroClient"
  python3 - "$synthetic_app/PrivacyInfo.xcprivacy" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["NSPrivacyTracking"] = 0
doc["NSPrivacyCollectedDataTypes"][0]["NSPrivacyCollectedDataTypeLinked"] = 1
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f)
PY
  local int_err=""
  if int_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 2>&1); then
    echo "Expected integer 0/1 in PrivacyInfo.xcprivacy negative control to fail" >&2
    exit 1
  fi
  if [[ "$int_err" != *"PrivacyInfo.xcprivacy mismatch"* ]]; then
    echo "Expected PrivacyInfo.xcprivacy mismatch error, got: $int_err" >&2
    exit 1
  fi

  cp "$REPO_ROOT/apps/ClientApple/PrivacyInfo.xcprivacy" "$synthetic_app/PrivacyInfo.xcprivacy"
  xcrun --sdk iphoneos clang -arch arm64 -g -c -fobjc-arc "$TMP_ROOT/clean_probe.m" -o "$TMP_ROOT/clean_probe.o"
  xcrun --sdk iphoneos clang -arch arm64 -g -fobjc-arc -framework Foundation "$TMP_ROOT/clean_probe.o" -o "$synthetic_app/VetroClient"
  local synthetic_dsym_bundle="$TMP_ROOT/synthetic.dSYM"
  local synthetic_dsym="$synthetic_dsym_bundle/Contents/Resources/DWARF/VetroClient"

  local missing_dsym_err=""
  if missing_dsym_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 2>&1); then
    echo "Expected missing Release dSYM negative control to fail" >&2
    exit 1
  fi
  if [[ "$missing_dsym_err" != *"missing archived Release dSYM binary"* ]]; then
    echo "Expected missing Release dSYM error, got: $missing_dsym_err" >&2
    exit 1
  fi

  rm -rf "$synthetic_dsym_bundle"
  xcrun dsymutil "$synthetic_app/VetroClient" -o "$synthetic_dsym_bundle"
  local missing_pos_dsym_err=""
  if missing_pos_dsym_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected missing dSYM positive control symbol to fail" >&2
    exit 1
  fi
  if [[ "$missing_pos_dsym_err" != *"missing expected Release dSYM positive control symbol"* ]]; then
    echo "Expected missing dSYM positive control symbol error, got: $missing_pos_dsym_err" >&2
    exit 1
  fi

  cat > "$TMP_ROOT/missing_legal_probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <sys/stat.h>
__attribute__((noinline)) int ClientAppBootstrap(void) { return 1; }
__attribute__((noinline)) int ThirdPartyNoticeCatalog(void) { return 2; }
int main(void) {
    struct stat st;
    (void)[NSUserDefaults standardUserDefaults];
    (void)stat("/", &st);
    return (int)mach_absolute_time() + ClientAppBootstrap() + ThirdPartyNoticeCatalog();
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -g -c -fobjc-arc "$TMP_ROOT/missing_legal_probe.m" -o "$TMP_ROOT/missing_legal_probe.o"
  xcrun --sdk iphoneos clang -arch arm64 -g -fobjc-arc -framework Foundation "$TMP_ROOT/missing_legal_probe.o" -o "$synthetic_app/VetroClient"
  rm -rf "$synthetic_dsym_bundle"
  xcrun dsymutil "$synthetic_app/VetroClient" -o "$synthetic_dsym_bundle"
  local missing_legal_err=""
  if missing_legal_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected missing Release legal link marker negative control to fail" >&2
    exit 1
  fi
  if [[ "$missing_legal_err" != *"missing required Release legal link marker"* ]]; then
    echo "Expected missing legal marker error, got: $missing_legal_err" >&2
    exit 1
  fi

  build_synthetic_release_probe() {
    local extra_marker=$1
    local extra_symbol=${2:-}
    local strip_binary=${3:-0}
    local probe_src="$TMP_ROOT/release_probe.m"
    local probe_obj="$TMP_ROOT/release_probe.o"
    cat > "$probe_src" <<OBJC
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <string.h>
#import <sys/stat.h>
__attribute__((noinline)) int ClientAppBootstrap(void) { return 1; }
__attribute__((noinline)) int ThirdPartyNoticeCatalog(void) { return 2; }
${extra_symbol}
static const char *const kMarkers[] = {
    "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/",
    "https://vetro.comonad.co.uk/privacy",
    "legal.termsOfUse",
    "legal.privacyPolicy",
    "upgrade.plansSection"${extra_marker}
};
int main(void) {
    struct stat st;
    (void)[NSUserDefaults standardUserDefaults];
    (void)stat("/", &st);
    int acc = ClientAppBootstrap() + ThirdPartyNoticeCatalog();
    for (size_t i = 0; i < sizeof(kMarkers) / sizeof(kMarkers[0]); i++) {
        acc += (int)strlen(kMarkers[i]);
    }
    return (int)mach_absolute_time() + acc;
}
OBJC
    xcrun --sdk iphoneos clang -arch arm64 -g -c -fobjc-arc "$probe_src" -o "$probe_obj"
    xcrun --sdk iphoneos clang -arch arm64 -g -fobjc-arc -framework Foundation "$probe_obj" -o "$synthetic_app/VetroClient"
    rm -rf "$synthetic_dsym_bundle"
    xcrun dsymutil "$synthetic_app/VetroClient" -o "$synthetic_dsym_bundle"
    if [ "$strip_binary" = "1" ]; then
      strip -x "$synthetic_app/VetroClient"
    fi
  }

  build_synthetic_release_probe "" "" 1
  audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym"

  build_synthetic_release_probe ', "vetro.uiTest.lastOpenedURL"' "" 0
  local debug_leak_err=""
  if debug_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected leaked DEBUG test marker negative control to fail" >&2
    exit 1
  fi
  if [[ "$debug_leak_err" != *"forbidden DEBUG test marker"* ]]; then
    echo "Expected forbidden DEBUG test marker error, got: $debug_leak_err" >&2
    exit 1
  fi

  build_synthetic_release_probe "" 'static __attribute__((used, noinline)) int ThirdPartyNoticeAudit(void) { return 3; }' 1
  local audit_leak_err=""
  if audit_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected leaked ThirdPartyNoticeAudit symbol negative control to fail" >&2
    exit 1
  fi
  if [[ "$audit_leak_err" != *"forbidden notice audit symbol"* ]] || [[ "$audit_leak_err" != *"ThirdPartyNoticeAudit"* ]]; then
    echo "Expected forbidden notice audit symbol error, got: $audit_leak_err" >&2
    exit 1
  fi

  build_synthetic_release_probe ', "XCTestConfigurationFilePath"' 'static __attribute__((used, noinline)) int isRunningUnderTests(void) { return 4; }' 1
  local bootstrap_leak_err=""
  if bootstrap_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected leaked test-only bootstrap symbol negative control to fail" >&2
    exit 1
  fi
  if [[ "$bootstrap_leak_err" != *"forbidden test-only bootstrap symbol"* ]] || [[ "$bootstrap_leak_err" != *"isRunningUnderTests"* ]]; then
    echo "Expected forbidden test-only bootstrap symbol error, got: $bootstrap_leak_err" >&2
    exit 1
  fi

  build_synthetic_release_probe ', "VETRO_DISABLE_BILLING"' "" 1
  local self_build_leak_err=""
  if self_build_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected leaked VETRO_DISABLE_BILLING token negative control to fail" >&2
    exit 1
  fi
  if [[ "$self_build_leak_err" != *"forbidden self-build token"* ]] || [[ "$self_build_leak_err" != *"VETRO_DISABLE_BILLING"* ]]; then
    echo "Expected forbidden self-build token error, got: $self_build_leak_err" >&2
    exit 1
  fi
}

verify_client_archive() {
  verify_negative_controls
  xcodegen generate --project apps --quiet

  local archive_path="$TMP_ROOT/VetroClient.xcarchive"
  xcodebuild archive \
    -project apps/Vetro.xcodeproj \
    -scheme VetroClient \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$archive_path" \
    -derivedDataPath "$TMP_ROOT/dd" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    -quiet

  local archived_app="$archive_path/Products/Applications/VetroClient.app"
  local archived_dsym="$archive_path/dSYMs/VetroClient.app.dSYM/Contents/Resources/DWARF/VetroClient"
  audit_archive_app "$archived_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$archived_dsym"
  echo "VetroClient Release archive verified: version 1.0, PrivacyInfo.xcprivacy, ThirdPartyNotices.json, legal links, required-reason symbols, and zero web-client, notice-audit, test-bootstrap, self-build, or DEBUG test assets."
}

verify_client_archive
