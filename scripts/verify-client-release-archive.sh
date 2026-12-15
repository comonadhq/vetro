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
if info.get("VetroAppGroupIdentifier") != "group.uk.co.comonad.vetro":
    sys.exit(f"unexpected VetroAppGroupIdentifier: {info.get('VetroAppGroupIdentifier')}")
url_types = info.get("CFBundleURLTypes") or []
url_schemes = {
    scheme
    for entry in url_types
    if isinstance(entry, dict)
    for scheme in entry.get("CFBundleURLSchemes", [])
}
if "vetro" not in url_schemes:
    sys.exit(f"missing vetro URL scheme in CFBundleURLTypes: {url_types}")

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
            "NSPrivacyAccessedAPITypeReasons": ["CA92.1", "1C8F.1"],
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

audit_widget_extension() {
  local widget_dir=$1
  local check_release_isolation=${2:-0}
  local dsym_binary=${3:-}

  python3 - "$widget_dir" "$check_release_isolation" "$dsym_binary" <<'PY'
import os, plistlib, re, subprocess, sys

widget_dir, check_release_isolation, dsym_binary = sys.argv[1:4]
info_path = os.path.join(widget_dir, "Info.plist")
privacy_path = os.path.join(widget_dir, "PrivacyInfo.xcprivacy")
binary_path = os.path.join(widget_dir, "VetroWidgets")

for required in (info_path, privacy_path, binary_path):
    if not os.path.isfile(required):
        sys.exit(f"missing archived widget extension file: {required}")

with open(info_path, "rb") as f:
    info = plistlib.load(f)
if info.get("CFBundleIdentifier") != "uk.co.comonad.vetro.client.widgets":
    sys.exit(f"unexpected widget CFBundleIdentifier: {info.get('CFBundleIdentifier')}")
if info.get("CFBundleDisplayName") != "Vetro":
    sys.exit(f"unexpected widget CFBundleDisplayName: {info.get('CFBundleDisplayName')}")
if info.get("CFBundleShortVersionString") != "1.0":
    sys.exit(f"unexpected widget CFBundleShortVersionString: {info.get('CFBundleShortVersionString')}")
if info.get("VetroAppGroupIdentifier") != "group.uk.co.comonad.vetro":
    sys.exit(f"unexpected widget VetroAppGroupIdentifier: {info.get('VetroAppGroupIdentifier')}")
ns_ext = info.get("NSExtension") or {}
if ns_ext.get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension":
    sys.exit(f"unexpected widget NSExtensionPointIdentifier: {ns_ext.get('NSExtensionPointIdentifier')}")

subprocess.run(["plutil", "-lint", privacy_path], check=True, stdout=subprocess.DEVNULL)
with open(privacy_path, "rb") as f:
    privacy = plistlib.load(f)

expected_widget_privacy = {
    "NSPrivacyTracking": False,
    "NSPrivacyTrackingDomains": [],
    "NSPrivacyCollectedDataTypes": [],
    "NSPrivacyAccessedAPITypes": [
        {
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
            "NSPrivacyAccessedAPITypeReasons": ["1C8F.1"],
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


if not strict_plist_equal(privacy, expected_widget_privacy):
    sys.exit(f"widget PrivacyInfo.xcprivacy mismatch: {privacy}")

otool_libs = subprocess.check_output(["otool", "-L", binary_path], text=True)
nm_undef = subprocess.check_output(["nm", "-u", binary_path], text=True)
binary_all_symbols = subprocess.check_output(["nm", binary_path], text=True)
strings_out = subprocess.check_output(["strings", "-", binary_path], text=True, errors="ignore")

linkage_corpus = otool_libs + "\n" + nm_undef + "\n" + binary_all_symbols
forbidden_heavy_frameworks = (
    "VetroTailnetGo",
    "VetroTailnet",
    "TailnetLive",
    "VideoToolbox",
    "StoreKit",
    "AVFoundation",
    "AudioToolbox",
    "NetworkAdapters",
    "CryptoNoise",
)
for heavy in forbidden_heavy_frameworks:
    if heavy in linkage_corpus:
        sys.exit(f"widget extension links forbidden heavy framework or module: {heavy}")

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
for symbol in nm_undef.splitlines() + objc_selectors:
    if forbidden_api_re.search(symbol):
        sys.exit(f"undeclared required-reason API symbol found in VetroWidgets archive: {symbol}")

if "NSUserDefaults" not in nm_undef:
    sys.exit("expected NSUserDefaults symbol missing from VetroWidgets audit input")

if check_release_isolation == "1":
    if not dsym_binary or not os.path.isfile(dsym_binary):
        sys.exit(f"missing archived widget Release dSYM binary: {dsym_binary}")
    dsym_symbols = subprocess.check_output(["nm", dsym_binary], text=True)
    dsym_strings = subprocess.check_output(["strings", "-", dsym_binary], text=True, errors="ignore")
    dsym_corpus = dsym_symbols + "\n" + dsym_strings
    for expected_symbol in ("VetroWidgetsBundle", "WidgetSnapshotStore"):
        if expected_symbol not in dsym_corpus:
            sys.exit(f"missing expected widget Release dSYM positive control symbol: {expected_symbol}")

    isolation_corpus = "\n".join((strings_out, binary_all_symbols, dsym_strings, dsym_symbols))
    binary_and_symbol_corpus = "\n".join((strings_out, binary_all_symbols, dsym_symbols))
    forbidden_tokens = (
        "VETRO_DISABLE_BILLING",
        "self-building",
        "Self-built client ready",
        "Self-built binary with billing disabled",
        "sparkle-project",
        "homebrew",
        "vetro.uiTest.lastOpenedURL",
        "--vetro-ui-test-",
        "isRunningUnderTests",
        "makeInMemoryStore",
        "XCTestConfigurationFilePath",
        "ThirdPartyNoticeAudit",
    )
    for token in forbidden_tokens:
        if token in binary_and_symbol_corpus or token in isolation_corpus:
            sys.exit(f"archived VetroWidgets artifact embeds forbidden token: {token}")
PY
}

audit_embedded_entitlements() {
  local bundle_path=$1
  local expected_group=$2
  local ent_xml="$TMP_ROOT/embedded-entitlements-$(basename "$bundle_path").xml"
  codesign -d --entitlements - --xml "$bundle_path" > "$ent_xml" 2>/dev/null
  python3 - "$bundle_path" "$expected_group" "$ent_xml" <<'PY'
import plistlib, sys

bundle_path, expected_group, ent_xml = sys.argv[1:4]
with open(ent_xml, "rb") as f:
    raw = f.read()
if not raw.strip():
    sys.exit(f"signed bundle has no embedded entitlements: {bundle_path}")
doc = plistlib.loads(raw)
if doc.get("get-task-allow") is True:
    sys.exit(f"signed Release bundle must not enable get-task-allow: {bundle_path}")
if "get-task-allow" in doc:
    sys.exit(f"signed Release bundle must not contain get-task-allow key: {bundle_path}")
groups = doc.get("com.apple.security.application-groups")
if groups != [expected_group]:
    sys.exit(f"signed bundle application-groups mismatch in {bundle_path}: {groups!r} (expected {[expected_group]!r})")
PY
}

audit_app_intents_metadata() {
  local app_dir=$1
  local widget_dir=$2

  python3 - "$app_dir" "$widget_dir" <<'PY'
import json, os, sys

app_dir, widget_dir = sys.argv[1:3]
app_meta = os.path.join(app_dir, "Metadata.appintents", "extract.actionsdata")
widget_meta = os.path.join(widget_dir, "Metadata.appintents", "extract.actionsdata")

for path in (app_meta, widget_meta):
    if not os.path.isfile(path):
        sys.exit(f"missing App Intents metadata file: {path}")

with open(app_meta, encoding="utf-8") as f:
    app_actions = json.load(f).get("actions", {})
with open(widget_meta, encoding="utf-8") as f:
    widget_actions = json.load(f).get("actions", {})

for name, expected_discoverable in (
    ("ConnectToMacIntent", True),
    ("ConnectToGroupIntent", True),
    ("LaunchVetroControlIntent", False),
):
    action = app_actions.get(name)
    if not action:
        sys.exit(f"VetroClient missing expected App Intent metadata: {name}")
    if action.get("supportedModes") != 2 and action.get("openAppWhenRun") is not True:
        sys.exit(f"VetroClient App Intent {name} must require foreground mode")
    if action.get("isDiscoverable") is not expected_discoverable:
        sys.exit(f"VetroClient App Intent {name} unexpected isDiscoverable: {action.get('isDiscoverable')}")

widget_launch = widget_actions.get("LaunchVetroControlIntent")
if not widget_launch:
    sys.exit("VetroWidgets missing LaunchVetroControlIntent metadata for Control Center")
if widget_launch.get("supportedModes") != 2 and widget_launch.get("openAppWhenRun") is not True:
    sys.exit("VetroWidgets LaunchVetroControlIntent must require foreground mode")
if widget_launch.get("isDiscoverable") is not False:
    sys.exit(f"VetroWidgets LaunchVetroControlIntent must not be discoverable: {widget_launch.get('isDiscoverable')}")

for duplicate in ("ConnectToMacIntent", "ConnectToGroupIntent"):
    if duplicate in widget_actions:
        sys.exit(f"VetroWidgets must not duplicate app-only shortcut intent: {duplicate}")
PY
}

audit_release_entitlements() {
  local entitlements_path=$1
  local expected_group=$2

  python3 - "$entitlements_path" "$expected_group" <<'PY'
import os, plistlib, subprocess, sys

entitlements_path, expected_group = sys.argv[1:3]
if not os.path.isfile(entitlements_path):
    sys.exit(f"missing Release entitlements file: {entitlements_path}")
subprocess.run(["plutil", "-lint", entitlements_path], check=True, stdout=subprocess.DEVNULL)
with open(entitlements_path, "rb") as f:
    doc = plistlib.load(f)
if "get-task-allow" in doc:
    sys.exit(f"Release entitlements must not contain get-task-allow: {entitlements_path}")
groups = doc.get("com.apple.security.application-groups")
if groups not in ([expected_group], ["$(VETRO_APP_GROUP_IDENTIFIER)"]):
    sys.exit(f"unexpected application-groups in {entitlements_path}: {groups}")
PY
}

audit_release_build_settings() {
  local target_name=$1
  local expected_bundle_id=$2
  local expected_entitlements=$3
  local expect_extension=${4:-0}

  local settings_file="$TMP_ROOT/build-settings-${target_name}.txt"
  xcodebuild -showBuildSettings -project apps/Vetro.xcodeproj -target "$target_name" -configuration Release > "$settings_file" 2>/dev/null
  python3 - "$target_name" "$expected_bundle_id" "$expected_entitlements" "$expect_extension" "$settings_file" <<'PY'
import re, sys

target_name, expected_bundle_id, expected_entitlements, expect_extension, settings_file = sys.argv[1:6]
settings = {}
with open(settings_file, encoding="utf-8") as f:
    for line in f:
        match = re.match(r"^\s*([A-Z0-9_]+)\s*=\s*(.*)$", line)
        if match:
            settings[match.group(1)] = match.group(2).strip()

checks = {
    "PRODUCT_BUNDLE_IDENTIFIER": expected_bundle_id,
    "VETRO_APP_GROUP_IDENTIFIER": "group.uk.co.comonad.vetro",
    "CODE_SIGN_ENTITLEMENTS": expected_entitlements,
    "MARKETING_VERSION": "1.0",
}
if expect_extension == "1":
    checks["APPLICATION_EXTENSION_API_ONLY"] = "YES"
    checks["SKIP_INSTALL"] = "YES"

for key, expected in checks.items():
    actual = settings.get(key)
    if actual != expected:
        sys.exit(f"unexpected Release {target_name} build setting {key}: {actual!r} (expected {expected!r})")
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
        "VetroAppGroupIdentifier": "group.uk.co.comonad.vetro",
        "CFBundleURLTypes": [
            {
                "CFBundleURLName": "uk.co.comonad.vetro.url",
                "CFBundleURLSchemes": ["vetro"],
            }
        ],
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

  # Widget extension negative controls
  local synthetic_widget="$TMP_ROOT/synthetic.appex"
  mkdir -p "$synthetic_widget"
  cp "$REPO_ROOT/apps/ClientApple/Widgets/PrivacyInfo.xcprivacy" "$synthetic_widget/PrivacyInfo.xcprivacy"
  python3 - "$synthetic_widget/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({
        "CFBundleIdentifier": "uk.co.comonad.vetro.client.widgets",
        "CFBundleDisplayName": "Vetro",
        "CFBundleShortVersionString": "1.0",
        "VetroAppGroupIdentifier": "group.uk.co.comonad.vetro",
        "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
    }, f)
PY

  cat > "$TMP_ROOT/widget_clean_probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
__attribute__((noinline)) int VetroWidgetsBundle(void) { return 1; }
__attribute__((noinline)) int WidgetSnapshotStore(void) { return 2; }
int main(void) {
    (void)[NSUserDefaults standardUserDefaults];
    return VetroWidgetsBundle() + WidgetSnapshotStore();
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -g -c -fobjc-arc "$TMP_ROOT/widget_clean_probe.m" -o "$TMP_ROOT/widget_clean_probe.o"
  xcrun --sdk iphoneos clang -arch arm64 -g -fobjc-arc -framework Foundation "$TMP_ROOT/widget_clean_probe.o" -o "$synthetic_widget/VetroWidgets"
  local widget_dsym_bundle="$TMP_ROOT/synthetic_widget.dSYM"
  local widget_dsym="$widget_dsym_bundle/Contents/Resources/DWARF/VetroWidgets"
  rm -rf "$widget_dsym_bundle"
  xcrun dsymutil "$synthetic_widget/VetroWidgets" -o "$widget_dsym_bundle"
  audit_widget_extension "$synthetic_widget" 1 "$widget_dsym"

  python3 - "$synthetic_widget/PrivacyInfo.xcprivacy" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["NSPrivacyAccessedAPITypes"][0]["NSPrivacyAccessedAPITypeReasons"] = ["CA92.1"]
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f)
PY
  local widget_privacy_err=""
  if widget_privacy_err=$(audit_widget_extension "$synthetic_widget" 1 "$widget_dsym" 2>&1); then
    echo "Expected widget missing 1C8F.1 privacy manifest negative control to fail" >&2
    exit 1
  fi
  if [[ "$widget_privacy_err" != *"widget PrivacyInfo.xcprivacy mismatch"* ]]; then
    echo "Expected widget PrivacyInfo.xcprivacy mismatch, got: $widget_privacy_err" >&2
    exit 1
  fi
  cp "$REPO_ROOT/apps/ClientApple/Widgets/PrivacyInfo.xcprivacy" "$synthetic_widget/PrivacyInfo.xcprivacy"

  cat > "$TMP_ROOT/widget_heavy_probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
__attribute__((noinline)) int VetroWidgetsBundle(void) { return 1; }
__attribute__((noinline)) int WidgetSnapshotStore(void) { return 2; }
int main(void) {
    (void)[NSUserDefaults standardUserDefaults];
    VTCompressionSessionRef session = NULL;
    (void)VTCompressionSessionCreate(NULL, 16, 16, kCMVideoCodecType_H264, NULL, NULL, NULL, NULL, NULL, &session);
    return VetroWidgetsBundle() + WidgetSnapshotStore();
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -g -c -fobjc-arc "$TMP_ROOT/widget_heavy_probe.m" -o "$TMP_ROOT/widget_heavy_probe.o"
  xcrun --sdk iphoneos clang -arch arm64 -g -fobjc-arc -framework Foundation -framework VideoToolbox "$TMP_ROOT/widget_heavy_probe.o" -o "$synthetic_widget/VetroWidgets"
  rm -rf "$widget_dsym_bundle"
  xcrun dsymutil "$synthetic_widget/VetroWidgets" -o "$widget_dsym_bundle"
  local widget_heavy_err=""
  if widget_heavy_err=$(audit_widget_extension "$synthetic_widget" 1 "$widget_dsym" 2>&1); then
    echo "Expected widget heavy VideoToolbox linkage negative control to fail" >&2
    exit 1
  fi
  if [[ "$widget_heavy_err" != *"forbidden heavy framework"* ]] || [[ "$widget_heavy_err" != *"VideoToolbox"* ]]; then
    echo "Expected forbidden heavy framework VideoToolbox error, got: $widget_heavy_err" >&2
    exit 1
  fi

  cat > "$TMP_ROOT/widget_self_build_probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <string.h>
__attribute__((noinline)) int VetroWidgetsBundle(void) { return 1; }
__attribute__((noinline)) int WidgetSnapshotStore(void) { return 2; }
static const char *const kWidgetMarkers[] = {
    "VETRO_DISABLE_BILLING"
};
int main(void) {
    (void)[NSUserDefaults standardUserDefaults];
    int acc = VetroWidgetsBundle() + WidgetSnapshotStore();
    for (size_t i = 0; i < sizeof(kWidgetMarkers) / sizeof(kWidgetMarkers[0]); i++) {
        acc += (int)strlen(kWidgetMarkers[i]);
    }
    return acc;
}
OBJC
  xcrun --sdk iphoneos clang -arch arm64 -g -c -fobjc-arc "$TMP_ROOT/widget_self_build_probe.m" -o "$TMP_ROOT/widget_self_build_probe.o"
  xcrun --sdk iphoneos clang -arch arm64 -g -fobjc-arc -framework Foundation "$TMP_ROOT/widget_self_build_probe.o" -o "$synthetic_widget/VetroWidgets"
  rm -rf "$widget_dsym_bundle"
  xcrun dsymutil "$synthetic_widget/VetroWidgets" -o "$widget_dsym_bundle"
  local widget_token_err=""
  if widget_token_err=$(audit_widget_extension "$synthetic_widget" 1 "$widget_dsym" 2>&1); then
    echo "Expected widget VETRO_DISABLE_BILLING negative control to fail" >&2
    exit 1
  fi
  if [[ "$widget_token_err" != *"archived VetroWidgets artifact embeds forbidden token"* ]]; then
    echo "Expected VetroWidgets forbidden token error, got: $widget_token_err" >&2
    exit 1
  fi

  local bad_entitlements="$TMP_ROOT/bad_release.entitlements"
  python3 - "$bad_entitlements" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({
        "com.apple.security.application-groups": ["group.uk.co.comonad.vetro"],
        "get-task-allow": True,
    }, f)
PY
  local ent_err=""
  if ent_err=$(audit_release_entitlements "$bad_entitlements" "group.uk.co.comonad.vetro" 2>&1); then
    echo "Expected Release entitlements get-task-allow negative control to fail" >&2
    exit 1
  fi
  if [[ "$ent_err" != *"get-task-allow"* ]]; then
    echo "Expected get-task-allow error, got: $ent_err" >&2
    exit 1
  fi

  # Signed embedded entitlements negative controls (using ad-hoc Mach-O code signature)
  local good_ent="$TMP_ROOT/good_signed.entitlements"
  local missing_group_ent="$TMP_ROOT/missing_group.entitlements"
  python3 - "$good_ent" "$missing_group_ent" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"com.apple.security.application-groups": ["group.uk.co.comonad.vetro"]}, f)
with open(sys.argv[2], "wb") as f:
    plistlib.dump({"com.apple.security.application-groups": []}, f)
PY
  local signed_probe="$TMP_ROOT/signed_probe_bin"
  cp "$synthetic_widget/VetroWidgets" "$signed_probe"
  codesign -f -s - --entitlements "$good_ent" "$signed_probe" >/dev/null 2>&1
  audit_embedded_entitlements "$signed_probe" "group.uk.co.comonad.vetro"

  codesign -f -s - --entitlements "$bad_entitlements" "$signed_probe" >/dev/null 2>&1
  local signed_gta_err=""
  if signed_gta_err=$(audit_embedded_entitlements "$signed_probe" "group.uk.co.comonad.vetro" 2>&1); then
    echo "Expected signed get-task-allow negative control to fail" >&2
    exit 1
  fi
  if [[ "$signed_gta_err" != *"get-task-allow"* ]]; then
    echo "Expected signed get-task-allow error, got: $signed_gta_err" >&2
    exit 1
  fi

  codesign -f -s - --entitlements "$missing_group_ent" "$signed_probe" >/dev/null 2>&1
  local signed_grp_err=""
  if signed_grp_err=$(audit_embedded_entitlements "$signed_probe" "group.uk.co.comonad.vetro" 2>&1); then
    echo "Expected signed missing App Group negative control to fail" >&2
    exit 1
  fi
  if [[ "$signed_grp_err" != *"application-groups mismatch"* ]]; then
    echo "Expected signed application-groups mismatch error, got: $signed_grp_err" >&2
    exit 1
  fi

  # App Intents metadata negative control: duplicate ConnectToMacIntent in VetroWidgets must fail
  local meta_app="$TMP_ROOT/meta_app"
  local meta_widget="$TMP_ROOT/meta_widget"
  mkdir -p "$meta_app/Metadata.appintents" "$meta_widget/Metadata.appintents"
  python3 - "$meta_app/Metadata.appintents/extract.actionsdata" "$meta_widget/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
app_doc = {
    "actions": {
        "ConnectToMacIntent": {"supportedModes": 2, "isDiscoverable": True},
        "ConnectToGroupIntent": {"supportedModes": 2, "isDiscoverable": True},
        "LaunchVetroControlIntent": {"supportedModes": 2, "isDiscoverable": False},
    }
}
widget_doc = {
    "actions": {
        "LaunchVetroControlIntent": {"supportedModes": 2, "isDiscoverable": False},
        "ConnectToMacIntent": {"supportedModes": 2, "isDiscoverable": True},
    }
}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(app_doc, f)
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump(widget_doc, f)
PY
  local meta_err=""
  if meta_err=$(audit_app_intents_metadata "$meta_app" "$meta_widget" 2>&1); then
    echo "Expected duplicate ConnectToMacIntent in VetroWidgets metadata to fail" >&2
    exit 1
  fi
  if [[ "$meta_err" != *"must not duplicate"* ]]; then
    echo "Expected duplicate shortcut intent error, got: $meta_err" >&2
    exit 1
  fi
}

verify_client_archive() {
  verify_negative_controls

  local archive_path=""
  local is_signed_archive=0
  if [[ "${1:-}" == "--signed-archive" ]]; then
    archive_path="${2:?missing archive path after --signed-archive}"
    is_signed_archive=1
  else
    xcodegen generate --project apps --quiet
    archive_path="$TMP_ROOT/VetroClient.xcarchive"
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
  fi

  audit_release_entitlements "$REPO_ROOT/apps/ClientApple/VetroClient.entitlements" "group.uk.co.comonad.vetro"
  audit_release_entitlements "$REPO_ROOT/apps/ClientApple/Widgets/VetroWidgets.entitlements" "group.uk.co.comonad.vetro"
  audit_release_build_settings "VetroClient" "uk.co.comonad.vetro.client" "ClientApple/VetroClient.entitlements" 0
  audit_release_build_settings "VetroWidgets" "uk.co.comonad.vetro.client.widgets" "ClientApple/Widgets/VetroWidgets.entitlements" 1

  local archived_app="$archive_path/Products/Applications/VetroClient.app"
  local archived_dsym="$archive_path/dSYMs/VetroClient.app.dSYM/Contents/Resources/DWARF/VetroClient"
  audit_archive_app "$archived_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$archived_dsym"

  local archived_widget="$archived_app/PlugIns/VetroWidgets.appex"
  local archived_widget_dsym="$archive_path/dSYMs/VetroWidgets.appex.dSYM/Contents/Resources/DWARF/VetroWidgets"
  audit_widget_extension "$archived_widget" 1 "$archived_widget_dsym"
  audit_app_intents_metadata "$archived_app" "$archived_widget"

  if [[ "$is_signed_archive" == "1" ]]; then
    audit_embedded_entitlements "$archived_app" "group.uk.co.comonad.vetro"
    audit_embedded_entitlements "$archived_widget" "group.uk.co.comonad.vetro"
    echo "Signed VetroClient and VetroWidgets Release archive verified: version 1.0 parity, PrivacyInfo.xcprivacy (CA92.1 + 1C8F.1), embedded signed entitlements, App Intents metadata, ThirdPartyNotices.json, legal links, required-reason symbols, and zero heavy widget frameworks, web-client, notice-audit, test-bootstrap, self-build, or DEBUG test assets."
  else
    echo "VetroClient and VetroWidgets Release archive verified: version 1.0 parity, PrivacyInfo.xcprivacy (CA92.1 + 1C8F.1), Release entitlements, App Intents metadata, ThirdPartyNotices.json, legal links, required-reason symbols, signed-entitlement negative controls, and zero heavy widget frameworks, web-client, notice-audit, test-bootstrap, self-build, or DEBUG test assets."
  fi
}

verify_client_archive "$@"
