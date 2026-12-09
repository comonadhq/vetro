#!/usr/bin/env bash
# [control:client-release-archive]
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
  local symbol_override=${3:-}

  python3 - "$app_dir" "$expected_notices" "$symbol_override" <<'PY'
import json, os, plistlib, re, subprocess, sys

app_dir, expected_notices, symbol_override = sys.argv[1:4]
info_path = os.path.join(app_dir, "Info.plist")
privacy_path = os.path.join(app_dir, "PrivacyInfo.xcprivacy")
notices_path = os.path.join(app_dir, "ThirdPartyNotices.json")
binary_path = os.path.join(app_dir, "VetroClient")

for required in (info_path, privacy_path, notices_path):
    if not os.path.isfile(required):
        sys.exit(f"missing archived bundle file: {required}")

with open(info_path, "rb") as f:
    info = plistlib.load(f)
assert info.get("CFBundleIdentifier") == "uk.co.comonad.vetro.client", info.get("CFBundleIdentifier")
assert info.get("CFBundleDisplayName") == "Vetro", info.get("CFBundleDisplayName")
assert info.get("CFBundleShortVersionString") == "1.0", info.get("CFBundleShortVersionString")
assert info.get("ITSAppUsesNonExemptEncryption") is False, info.get("ITSAppUsesNonExemptEncryption")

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
    assert f1.read() == f2.read(), "archived ThirdPartyNotices.json differs from repository resource"
notices = json.load(open(notices_path, encoding="utf-8"))
assert all(e["id"] != "github.com/tailscale/web-client-prebuilt" for e in notices["entries"])

if symbol_override:
    symbols = open(symbol_override, encoding="utf-8").read()
else:
    if not os.path.isfile(binary_path):
        sys.exit(f"missing archived executable: {binary_path}")
    symbols = subprocess.check_output(["nm", "-u", binary_path], text=True)
    strings_out = subprocess.check_output(["strings", binary_path], text=True, errors="ignore")
    for forbidden_asset in ("Inter.var.latin", "web-client-prebuilt"):
        if forbidden_asset in strings_out:
            sys.exit(f"archived binary still embeds forbidden web client asset: {forbidden_asset}")

forbidden_api_re = re.compile(
    r"(^|[^A-Za-z0-9_])(_?statfs|_?statvfs|_?fstatfs|_?fstatvfs|_?getattrlist|_?fgetattrlist|_?getattrlistat|"
    r"activeInputModes|volumeAvailableCapacity|volumeTotalCapacity|systemFreeSize|systemSize)($|[^A-Za-z0-9_])",
    re.IGNORECASE,
)
for line in symbols.splitlines():
    if forbidden_api_re.search(line):
        sys.exit(f"undeclared required-reason API symbol found in VetroClient archive: {line}")

required_markers = ("NSUserDefaults", "_stat", "_mach_absolute_time")
for marker in required_markers:
    if marker not in symbols:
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

  local bad_syms="$TMP_ROOT/bad-symbols.txt"
  printf '%s\n' "_OBJC_CLASS_\$_NSUserDefaults" "_stat" "_mach_absolute_time" "_statfs" >"$bad_syms"
  if audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" "$bad_syms" >/dev/null 2>&1; then
    echo "Expected undeclared _statfs symbol negative control to fail" >&2
    exit 1
  fi

  local good_syms="$TMP_ROOT/good-symbols.txt"
  printf '%s\n' "_OBJC_CLASS_\$_NSUserDefaults" "_stat" "_mach_absolute_time" >"$good_syms"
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
  if int_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" "$good_syms" 2>&1); then
    echo "Expected integer 0/1 in PrivacyInfo.xcprivacy negative control to fail" >&2
    exit 1
  fi
  if [[ "$int_err" != *"PrivacyInfo.xcprivacy mismatch"* ]]; then
    echo "Expected PrivacyInfo.xcprivacy mismatch error, got: $int_err" >&2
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
  audit_archive_app "$archived_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json"
  echo "VetroClient Release archive verified: version 1.0, PrivacyInfo.xcprivacy, ThirdPartyNotices.json, required-reason symbols, and zero web-client assets."
}

verify_client_archive
