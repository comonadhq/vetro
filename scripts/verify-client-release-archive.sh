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
from collections import Counter
import json, os, plistlib, re, struct, subprocess, sys, unicodedata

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
uses_non_exempt = info.get("ITSAppUsesNonExemptEncryption")
compliance_code = info.get("ITSEncryptionExportComplianceCode")
if uses_non_exempt is False:
    if compliance_code is not None:
        sys.exit(
            f"unexpected ITSEncryptionExportComplianceCode when ITSAppUsesNonExemptEncryption is false: {compliance_code!r}"
        )
elif uses_non_exempt is True:
    if not isinstance(compliance_code, str) or not compliance_code.strip():
        sys.exit(
            "ITSAppUsesNonExemptEncryption is true without ITSEncryptionExportComplianceCode"
        )
else:
    sys.exit(f"missing or invalid ITSAppUsesNonExemptEncryption: {uses_non_exempt!r}")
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
        "https://vetro.comonad.co.uk/terms",
        "https://vetro.comonad.co.uk/privacy",
        "https://vetro.comonad.co.uk/support",
        "legal.termsOfUse",
        "legal.privacyPolicy",
        "upgrade.plansSection",
    )
    for marker in required_legal_markers:
        if not re.search(re.escape(marker) + r"(?![\w#/?.-])", strings_out):
            sys.exit(f"missing required Release legal link marker: {marker}")
    if "lobby.trySampleMac" not in strings_out:
        sys.exit("missing the sample Mac of the first screen in the Release binary")

    isolation_corpus = "\n".join((strings_out, binary_all_symbols, dsym_strings, dsym_symbols))
    binary_and_symbol_corpus = "\n".join((strings_out, binary_all_symbols, dsym_symbols))
    isolation_errors = []

    forbidden_debug_markers = (
        "vetro.uiTest.lastOpenedURL",
        "--vetro-ui-test-",
        "ui-test-screen",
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

    left_out_markers = (
        "MicrophonePageView",
        "LentMicrophone",
        "LongEar",
        "MicrophoneBannerView",
    )
    for marker in left_out_markers:
        if marker in binary_and_symbol_corpus:
            isolation_errors.append(f"archived Release artifact embeds a part that is not ready: {marker}")
    for folder, _, names in os.walk(app_dir):
        if any(os.path.splitext(name)[0] == "WordLine" for name in names):
            isolation_errors.append(f"archived Release artifact embeds the texts of a part that is not ready: {folder}")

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
from collections import Counter
import json, os, plistlib, re, struct, subprocess, sys, unicodedata

app_dir, widget_dir = sys.argv[1:3]
app_meta = os.path.join(app_dir, "Metadata.appintents", "extract.actionsdata")
widget_meta = os.path.join(widget_dir, "Metadata.appintents", "extract.actionsdata")
expected_langs = [
    "en-GB",
    "zh-Hans",
    "ja",
    "ko",
    "de",
    "fr",
    "es",
    "pt-BR",
    "it",
]
forbidden_words = {
    "mac",
    "macs",
    "macbook",
    "macbooks",
    "imac",
    "imacs",
    "macos",
    "osx",
    "iphone",
    "iphones",
    "ipad",
    "ipads",
    "ipados",
    "ios",
    "apple",
    "siri",
    "watch",
    "watchos",
    "tvos",
    "visionos",
    "airpods",
    "homepod",
    "carplay",
    "icloud",
    "facetime",
    "imessage",
}
forbidden_text_re = re.compile(
    r"(?<![A-Za-z])("
    r"macs?|macbooks?|imacs?|macos|osx|iphones?|ipads?|ipados|ios|apple|siri|watch|watchos|tvos|visionos|"
    r"airpods|homepod|carplay|icloud|facetime|imessage|control\s+center"
    r")(?![A-Za-z])",
    re.IGNORECASE,
)
apple_ssu_prefixes = {
    "de": ("hey Siri ", "Siri "),
    "es": ("oye Siri ", "Siri "),
    "fr": ("dis Siri ", "Siri "),
    "it": ("ehi Siri ", "Siri "),
    "ja": ("hey Siri ", "Siri "),
    "ko": ("Siri야 ", "Siri "),
    "pt-BR": ("e aí Siri ", "Siri "),
}
apple_ssu_facetime_negatives = {
    "es": {"FaceTime con Vetro"},
    "fr": {"lance un Facetime sur Vetro"},
    "it": {"FaceTime Vetro"},
    "ja": {"Vetro FaceTime"},
    "ko": {"Vetro FaceTime"},
    "pt-BR": {"FaceTime Vetro"},
}
camel_token_re = re.compile(r"[A-Z]+(?=[A-Z][a-z]|[^A-Za-z]|$)|[A-Z]?[a-z]+|[0-9]+")
any_placeholder_re = re.compile(r"\$\{([^}]*)\}")
valid_placeholder_name_re = re.compile(r"^[A-Za-z0-9_]+$")


def extract_placeholders(origin: str, text: str, errors: list[str]) -> Counter:
    counts: Counter = Counter()
    for match in any_placeholder_re.finditer(text):
        token = match.group(1)
        if not valid_placeholder_name_re.fullmatch(token):
            errors.append(f"ITMS-90626 malformed placeholder '${{{token}}}' in {origin}: {text!r}")
        else:
            counts[token] += 1
    stripped = any_placeholder_re.sub("", text)
    if "$" in stripped or "{" in stripped or "}" in stripped:
        errors.append(f"ITMS-90626 malformed placeholder delimiter in {origin}: {text!r}")
    return counts


def load_strings(path: str):
    with open(path, "rb") as f:
        raw = f.read()
    try:
        return plistlib.loads(raw)
    except Exception:
        xml_bytes = subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", path])
        return plistlib.loads(xml_bytes)


def find_forbidden_text(text: str):
    match = forbidden_text_re.search(text)
    return match.group(1) if match else None


def find_forbidden_ident(ident: str):
    direct = find_forbidden_text(ident)
    if direct:
        return direct
    for segment in re.findall(r"[A-Za-z0-9]+", ident):
        tokens = camel_token_re.findall(segment)
        for i in range(len(tokens)):
            for span in (1, 2, 3):
                if i + span <= len(tokens):
                    joined = "".join(tokens[i : i + span])
                    if joined.lower() in forbidden_words:
                        return joined
    return None


def strip_apple_ssu_prefix(lang: str, text: str) -> str:
    low = text.lower()
    for prefix in apple_ssu_prefixes.get(lang, ()):
        if low.startswith(prefix.lower()):
            return text[len(prefix) :]
    return text


def check_text(origin: str, text: str, errors: list[str]):
    hit = find_forbidden_text(text)
    if hit:
        errors.append(f"ITMS-90626 forbidden Siri Support term {hit!r} in {origin}: {text!r}")


def check_ident(origin: str, ident: str, errors: list[str]):
    hit = find_forbidden_ident(ident)
    if hit:
        errors.append(f"ITMS-90626 forbidden Siri Support identifier term {hit!r} in {origin}: {ident!r}")


def collect_localized_resource(obj, origin: str, keys: set[str], errors: list[str], required: bool = False):
    found_key = False
    if isinstance(obj, str):
        if obj.strip():
            found_key = True
            keys.add(obj)
            check_text(origin, obj, errors)
    elif isinstance(obj, dict):
        key = obj.get("key")
        if isinstance(key, str) and key.strip():
            found_key = True
            keys.add(key)
            check_text(origin, key, errors)
        for alt in obj.get("alternatives", []):
            if isinstance(alt, str) and alt:
                check_text(f"{origin}.alternatives", alt, errors)
    if required and not found_key:
        errors.append(f"ITMS-90626 missing required localized resource key at {origin}")


for path in (app_meta, widget_meta):
    if not os.path.isfile(path):
        sys.exit(f"missing App Intents metadata file: {path}")

with open(app_meta, encoding="utf-8") as f:
    app_doc = json.load(f)
with open(widget_meta, encoding="utf-8") as f:
    widget_doc = json.load(f)

app_actions = app_doc.get("actions", {})
widget_actions = widget_doc.get("actions", {})

for name, expected_discoverable, expected_mode, expected_auth in (
    ("ConnectToHostIntent", True, 2, 1),
    ("ConnectToGroupIntent", True, 2, 1),
    ("LaunchVetroControlIntent", False, 2, 1),
    ("LockHostIntent", True, 1, 1),
    ("SleepHostIntent", True, 1, 1),
    ("RunHostPowerControlIntent", False, 2, 1),
):
    action = app_actions.get(name)
    if not action:
        sys.exit(f"VetroClient missing expected App Intent metadata: {name}")
    if expected_mode == 2:
        if action.get("supportedModes") != 2 and action.get("openAppWhenRun") is not True:
            sys.exit(f"VetroClient App Intent {name} must require foreground mode")
    elif action.get("supportedModes") != 1:
        sys.exit(f"VetroClient App Intent {name} must support background mode, got: {action.get('supportedModes')}")
    if action.get("authenticationPolicy") != expected_auth:
        sys.exit(f"VetroClient App Intent {name} must require authentication, got: {action.get('authenticationPolicy')}")
    if action.get("isDiscoverable") is not expected_discoverable:
        sys.exit(f"VetroClient App Intent {name} unexpected isDiscoverable: {action.get('isDiscoverable')}")

if "WakeHostIntent" in app_actions:
    sys.exit("VetroClient must not offer Wake Computer without the multicast entitlement: WakeHostIntent")

for name, expected_auth in (
    ("LaunchVetroControlIntent", 1),
    ("RunHostPowerControlIntent", 1),
):
    widget_control = widget_actions.get(name)
    if not widget_control:
        sys.exit(f"VetroWidgets missing {name} metadata for Control Center")
    if widget_control.get("supportedModes") != 2 and widget_control.get("openAppWhenRun") is not True:
        sys.exit(f"VetroWidgets {name} must require foreground mode")
    if widget_control.get("authenticationPolicy") != expected_auth:
        sys.exit(f"VetroWidgets {name} must require authentication, got: {widget_control.get('authenticationPolicy')}")
    if widget_control.get("isDiscoverable") is not False:
        sys.exit(f"VetroWidgets {name} must not be discoverable: {widget_control.get('isDiscoverable')}")

for duplicate in (
    "ConnectToHostIntent",
    "ConnectToMacIntent",
    "ConnectToGroupIntent",
    "LockHostIntent",
    "SleepHostIntent",
    "WakeHostIntent",
):
    if duplicate in widget_actions:
        sys.exit(f"VetroWidgets must not duplicate app-only shortcut intent: {duplicate}")

for widget_config in (
    "VetroHostWidgetConfiguration",
    "VetroControlCenterConfiguration",
    "VetroControlCenterPowerConfiguration",
):
    if widget_config not in widget_actions:
        sys.exit(f"VetroWidgets missing expected App Intent metadata: {widget_config}")

app_entities = app_doc.get("entities", {})
for entity_name in ("WidgetHostEntity", "WidgetGroupEntity"):
    if entity_name not in app_entities:
        sys.exit(f"VetroClient missing expected App Entity metadata: {entity_name}")

widget_entities = widget_doc.get("entities", {})
if "WidgetHostEntity" not in widget_entities:
    sys.exit("VetroWidgets missing expected App Entity metadata: WidgetHostEntity")

for bundle_label, bundle_doc in (("VetroClient", app_doc), ("VetroWidgets", widget_doc)):
    raw_enums = bundle_doc.get("enums") or {}
    enum_ids = (
        set(raw_enums.keys())
        if isinstance(raw_enums, dict)
        else {str(e.get("identifier") or e.get("typeName") or "") for e in raw_enums if isinstance(e, dict)}
    )
    if "HostPowerControlAction" not in enum_ids:
        sys.exit(f"{bundle_label} missing expected App Enum metadata: HostPowerControlAction")

errors: list[str] = []


def parse_ssu_training(lines: list[str]) -> dict[str, dict[str, list[str]]]:
    intents: dict[str, dict[str, list[str]]] = {}
    in_intents = False
    intents_indent = -1
    current_intent: str | None = None
    in_training = False
    training_indent = -1
    current_locale: str | None = None
    in_utterances = False
    utterances_indent = -1
    for raw_line in lines:
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if not in_intents:
            if stripped == "intents:":
                in_intents = True
                intents_indent = indent
            continue
        if indent < intents_indent or (indent == intents_indent and not stripped.startswith("-")):
            break
        if stripped.startswith("- metadata:"):
            current_intent = None
            in_training = False
            current_locale = None
            in_utterances = False
            continue
        if stripped.startswith("name:") and current_intent is None and not in_training:
            val = stripped[5:].strip().strip("'\"")
            if val:
                current_intent = val
                intents.setdefault(current_intent, {})
            continue
        if stripped == "training:" and current_intent is not None:
            in_training = True
            training_indent = indent
            current_locale = None
            in_utterances = False
            continue
        if in_training:
            if indent < training_indent or (indent == training_indent and not stripped.startswith("-")):
                in_training = False
                current_locale = None
                in_utterances = False
                continue
            if stripped.startswith("- locale:"):
                current_locale = stripped[9:].strip().strip("'\"")
                if current_locale and current_intent is not None:
                    intents[current_intent].setdefault(current_locale, [])
                in_utterances = False
                continue
            if stripped.startswith("utterances:") and current_locale is not None:
                rest = stripped[11:].strip()
                in_utterances = rest == ""
                utterances_indent = indent
                continue
            if in_utterances and current_intent is not None and current_locale is not None:
                if indent < utterances_indent or (indent == utterances_indent and not stripped.startswith("- ")):
                    in_utterances = False
                    continue
                if stripped.startswith("- "):
                    utt = stripped[2:].strip().strip("'\"")
                    if utt:
                        intents[current_intent][current_locale].append(utt)
    return intents


def extract_flatbuffer_strings(raw: bytes) -> list[str]:
    strings: list[str] = []
    i = 0
    n = len(raw)
    while i + 5 <= n:
        slen = struct.unpack_from("<I", raw, i)[0]
        if 1 <= slen <= 512 and i + 4 + slen < n and raw[i + 4 + slen] == 0:
            chunk = raw[i + 4 : i + 4 + slen]
            if b"\x00" not in chunk:
                try:
                    text = chunk.decode("utf-8")
                    if all(ch in "\t\n\r" or unicodedata.category(ch) not in ("Cc", "Cs", "Co", "Cn") for ch in text):
                        strings.append(text)
                        i += 4 + slen + 1
                        continue
                except UnicodeDecodeError:
                    pass
        i += 1
    return strings


def audit_siri_compliance(label: str, bundle_dir: str, doc: dict, expect_shortcuts: bool):
    loc_keys: set[str] = set()
    shortcut_phrase_params: dict[str, set[str]] = {}
    action_params: dict[str, set[str]] = {}

    for action_id, action in doc.get("actions", {}).items():
        check_ident(f"{label}.actions.{action_id}.identifier", action.get("identifier", action_id), errors)
        check_ident(
            f"{label}.actions.{action_id}.fullyQualifiedTypeName",
            action.get("fullyQualifiedTypeName", ""),
            errors,
        )
        collect_localized_resource(
            action.get("title"),
            f"{label}.actions.{action_id}.title",
            loc_keys,
            errors,
            required=True,
        )
        desc = action.get("descriptionMetadata") or {}
        collect_localized_resource(
            desc.get("descriptionText"),
            f"{label}.actions.{action_id}.description",
            loc_keys,
            errors,
            required=True,
        )
        for idx, kw in enumerate(desc.get("searchKeywords") or []):
            collect_localized_resource(
                kw,
                f"{label}.actions.{action_id}.searchKeywords[{idx}]",
                loc_keys,
                errors,
            )
        param_names: set[str] = set()
        for param in action.get("parameters") or []:
            pname = param.get("name", "")
            if pname:
                param_names.add(pname)
                check_ident(f"{label}.actions.{action_id}.parameters.{pname}.name", pname, errors)
            collect_localized_resource(
                param.get("title"),
                f"{label}.actions.{action_id}.parameters.{pname}.title",
                loc_keys,
                errors,
                required=True,
            )
        action_params[action_id] = param_names
        summary = action.get("parameterSummary")
        if summary is not None:
            collect_localized_resource(summary, f"{label}.actions.{action_id}.parameterSummary", loc_keys, errors)

    observed_shortcuts: dict[str, set[str]] = {}
    for idx, shortcut in enumerate(doc.get("autoShortcuts") or []):
        action_id = shortcut.get("actionIdentifier", "")
        check_ident(f"{label}.autoShortcuts[{idx}].actionIdentifier", action_id, errors)
        collect_localized_resource(
            shortcut.get("shortTitle"),
            f"{label}.autoShortcuts[{idx}].shortTitle",
            loc_keys,
            errors,
            required=True,
        )
        if action_id not in action_params:
            errors.append(f"ITMS-90626 autoShortcuts[{idx}] references unknown action {action_id!r} in {label}")
        allowed_placeholders = {"applicationName"} | action_params.get(action_id, set())
        action_phrases = observed_shortcuts.setdefault(action_id, set())
        for pt_idx, pt in enumerate(shortcut.get("phraseTemplates") or []):
            pt_keys: set[str] = set()
            collect_localized_resource(
                pt,
                f"{label}.autoShortcuts[{idx}].phraseTemplates[{pt_idx}]",
                pt_keys,
                errors,
                required=True,
            )
            for k in pt_keys:
                template_placeholders = extract_placeholders(
                    f"{label}.autoShortcuts[{idx}] ({action_id}) phrase template", k, errors
                )
                if template_placeholders.get("applicationName", 0) != 1:
                    errors.append(
                        f"ITMS-90626 shortcut phrase template {k!r} for {action_id} in {label} must contain exactly one applicationName placeholder"
                    )
                unknown_template = sorted(set(template_placeholders) - allowed_placeholders)
                if unknown_template:
                    errors.append(
                        f"ITMS-90626 unknown placeholder(s) {unknown_template} in {label}.autoShortcuts[{idx}] ({action_id}) phrase template {k!r}"
                    )
                if k in shortcut_phrase_params:
                    shortcut_phrase_params[k] = shortcut_phrase_params[k] & allowed_placeholders
                else:
                    shortcut_phrase_params[k] = set(allowed_placeholders)
                action_phrases.add(k)

    if expect_shortcuts:
        expected_auto_shortcuts = {
            "ConnectToHostIntent": {
                "Connect to ${host} in ${applicationName}",
                "Open ${host} with ${applicationName}",
            },
            "ConnectToGroupIntent": {
                "Connect to ${group} in ${applicationName}",
                "Open ${group} with ${applicationName}",
            },
            "LockHostIntent": {
                "Lock ${host} in ${applicationName}",
            },
            "SleepHostIntent": {
                "Sleep ${host} in ${applicationName}",
            },
        }
        for expected_action, expected_phrases in sorted(expected_auto_shortcuts.items()):
            if expected_action not in observed_shortcuts:
                errors.append(f"ITMS-90626 missing autoShortcuts entry for {expected_action} in {label}")
                continue
            missing_phrases = sorted(expected_phrases - observed_shortcuts[expected_action])
            if missing_phrases:
                errors.append(
                    f"ITMS-90626 missing autoShortcuts phrase template(s) for {expected_action} in {label}: {missing_phrases}"
                )

    for entity_id, entity in doc.get("entities", {}).items():
        check_ident(f"{label}.entities.{entity_id}.typeName", entity.get("typeName", entity_id), errors)
        check_ident(
            f"{label}.entities.{entity_id}.fullyQualifiedTypeName",
            entity.get("fullyQualifiedTypeName", ""),
            errors,
        )
        collect_localized_resource(
            entity.get("displayTypeName"),
            f"{label}.entities.{entity_id}.displayTypeName",
            loc_keys,
            errors,
            required=True,
        )
        collect_localized_resource(
            entity.get("numericFormatTypeName"),
            f"{label}.entities.{entity_id}.numericFormatTypeName",
            loc_keys,
            errors,
        )
        for prop in entity.get("properties") or []:
            pname = prop.get("name", "")
            if pname:
                check_ident(f"{label}.entities.{entity_id}.properties.{pname}.name", pname, errors)
            collect_localized_resource(
                prop.get("title"),
                f"{label}.entities.{entity_id}.properties.{pname}.title",
                loc_keys,
                errors,
            )

    raw_enums = doc.get("enums") or []
    enum_pairs = (
        list(raw_enums.items())
        if isinstance(raw_enums, dict)
        else [(str(e.get("identifier") or e.get("typeName") or idx), e) for idx, e in enumerate(raw_enums) if isinstance(e, dict)]
    )
    for enum_id, enum_obj in enum_pairs:
        check_ident(f"{label}.enums.{enum_id}.typeName", enum_obj.get("typeName", enum_id), errors)
        collect_localized_resource(
            enum_obj.get("displayTypeName"),
            f"{label}.enums.{enum_id}.displayTypeName",
            loc_keys,
            errors,
        )
        for case in enum_obj.get("cases") or []:
            collect_localized_resource(
                case.get("displayRepresentation", {}).get("title")
                if isinstance(case.get("displayRepresentation"), dict)
                else case.get("title"),
                f"{label}.enums.{enum_id}.cases",
                loc_keys,
                errors,
            )

    for lang in expected_langs:
        lproj = os.path.join(bundle_dir, f"{lang}.lproj")
        loc_path = os.path.join(lproj, "Localizable.strings")
        if not os.path.isfile(loc_path):
            errors.append(f"ITMS-90626 missing {label}/{lang}.lproj/Localizable.strings for App Intents")
            continue
        loc_table = load_strings(loc_path)
        for key in sorted(loc_keys):
            val = loc_table.get(key)
            if not isinstance(val, str) or not val.strip():
                errors.append(f"ITMS-90626 missing localized App Intent string {key!r} in {label}/{lang}.lproj/Localizable.strings")
            else:
                check_text(f"{label}/{lang}.lproj/Localizable.strings[{key!r}]", val, errors)

        if expect_shortcuts:
            sc_path = os.path.join(lproj, "AppShortcuts.strings")
            if not os.path.isfile(sc_path):
                errors.append(f"ITMS-90626 missing {label}/{lang}.lproj/AppShortcuts.strings")
                continue
            sc_table = load_strings(sc_path)
            for sc_key, sc_val in sorted(sc_table.items()):
                check_text(f"{label}/{lang}.lproj/AppShortcuts.strings key", sc_key, errors)
                if not isinstance(sc_val, str) or not sc_val.strip():
                    errors.append(f"ITMS-90626 empty AppShortcuts string for {sc_key!r} in {label}/{lang}.lproj")
                else:
                    check_text(f"{label}/{lang}.lproj/AppShortcuts.strings[{sc_key!r}]", sc_val, errors)
                    if sc_key not in shortcut_phrase_params:
                        expected_sc_ph = extract_placeholders(
                            f"{label}/{lang}.lproj/AppShortcuts.strings key", sc_key, errors
                        )
                        if expected_sc_ph.get("applicationName", 0) != 1:
                            errors.append(
                                f"ITMS-90626 AppShortcuts phrase {sc_key!r} in {label}/{lang}.lproj/AppShortcuts.strings must contain exactly one applicationName placeholder"
                            )
                        actual_sc_ph = extract_placeholders(
                            f"{label}/{lang}.lproj/AppShortcuts.strings[{sc_key!r}]", sc_val, errors
                        )
                        if actual_sc_ph != expected_sc_ph:
                            errors.append(
                                f"ITMS-90626 placeholder mismatch in {label}/{lang}.lproj/AppShortcuts.strings[{sc_key!r}]: "
                                f"expected {dict(sorted(expected_sc_ph.items()))}, got {dict(sorted(actual_sc_ph.items()))} in {sc_val!r}"
                            )
            for phrase_key, allowed_placeholders in sorted(shortcut_phrase_params.items()):
                expected_placeholders = extract_placeholders(
                    f"{label}/{lang}.lproj/AppShortcuts.strings template", phrase_key, errors
                )
                if expected_placeholders.get("applicationName", 0) != 1:
                    errors.append(
                        f"ITMS-90626 shortcut phrase template {phrase_key!r} in {label} must contain exactly one applicationName placeholder"
                    )
                unknown_template = sorted(set(expected_placeholders) - allowed_placeholders)
                if unknown_template:
                    errors.append(
                        f"ITMS-90626 unknown placeholder(s) {unknown_template} in {label} phrase template {phrase_key!r}"
                    )
                val = sc_table.get(phrase_key)
                if not isinstance(val, str) or not val.strip():
                    errors.append(f"ITMS-90626 missing AppShortcuts phrase {phrase_key!r} in {label}/{lang}.lproj/AppShortcuts.strings")
                    continue
                actual_placeholders = extract_placeholders(
                    f"{label}/{lang}.lproj/AppShortcuts.strings[{phrase_key!r}]", val, errors
                )
                unknown = sorted(set(actual_placeholders) - allowed_placeholders)
                if unknown:
                    errors.append(
                        f"ITMS-90626 unknown placeholder(s) {unknown} in {label}/{lang}.lproj/AppShortcuts.strings[{phrase_key!r}]: {val!r}"
                    )
                if actual_placeholders != expected_placeholders:
                    errors.append(
                        f"ITMS-90626 placeholder mismatch in {label}/{lang}.lproj/AppShortcuts.strings[{phrase_key!r}]: "
                        f"expected {dict(sorted(expected_placeholders.items()))}, got {dict(sorted(actual_placeholders.items()))} in {val!r}"
                    )

    ssu_path = os.path.join(bundle_dir, "Metadata.appintents", "root.ssu.yaml")
    has_ssu_yaml = os.path.isfile(ssu_path)
    nlu_paths = {
        lang: os.path.join(bundle_dir, f"{lang}.lproj", "nlu.appintents", "nlu.lzfse")
        for lang in expected_langs
    }
    has_nlu_lzfse = any(os.path.isfile(p) for p in nlu_paths.values())

    if expect_shortcuts and not has_ssu_yaml and not has_nlu_lzfse:
        errors.append(
            f"ITMS-90626 missing SSU training artifacts (root.ssu.yaml or <lang>.lproj/nlu.appintents/nlu.lzfse) in {label}"
        )

    if has_ssu_yaml:
        with open(ssu_path, encoding="utf-8") as f:
            ssu_lines = f.readlines()
        for lineno, line in enumerate(ssu_lines, 1):
            stripped = line.strip()
            if not stripped or stripped.startswith("bundleIdentifier:") or stripped.startswith("$ref:"):
                continue
            hit = find_forbidden_ident(stripped)
            if hit:
                errors.append(
                    f"ITMS-90626 forbidden Siri Support term {hit!r} in {label}/Metadata.appintents/root.ssu.yaml:L{lineno}: {stripped!r}"
                )
        if expect_shortcuts:
            ssu_intents = parse_ssu_training(ssu_lines)
            for required_intent, min_utts in (
                ("ConnectToHostIntent", 2),
                ("ConnectToGroupIntent", 2),
                ("LockHostIntent", 1),
                ("SleepHostIntent", 1),
            ):
                matched_locales: dict[str, list[str]] = {}
                for intent_name, locale_map in ssu_intents.items():
                    if intent_name == required_intent or intent_name.startswith(f"{required_intent}_"):
                        for loc, utts in locale_map.items():
                            matched_locales.setdefault(loc, []).extend(utts)
                if not matched_locales:
                    errors.append(
                        f"ITMS-90626 missing SSU training intent {required_intent} in {label}/Metadata.appintents/root.ssu.yaml"
                    )
                    continue
                for lang in expected_langs:
                    if len(matched_locales.get(lang, [])) < min_utts:
                        errors.append(
                            f"ITMS-90626 missing SSU training utterances for {required_intent} ({lang}) in {label}/Metadata.appintents/root.ssu.yaml"
                        )

    if has_nlu_lzfse:
        for lang in expected_langs:
            nlu_path = nlu_paths[lang]
            if not os.path.isfile(nlu_path):
                errors.append(f"ITMS-90626 missing {label}/{lang}.lproj/nlu.appintents/nlu.lzfse")
                continue
            try:
                raw_nlu = subprocess.check_output(
                    ["/usr/bin/compression_tool", "-decode", "-a", "lzfse", "-i", nlu_path]
                )
            except subprocess.CalledProcessError as exc:
                errors.append(f"ITMS-90626 failed to decode {label}/{lang}.lproj/nlu.appintents/nlu.lzfse: {exc}")
                continue
            fb_strings = extract_flatbuffer_strings(raw_nlu)
            fb_set = set(fb_strings)
            if lang not in fb_set:
                errors.append(
                    f"ITMS-90626 missing SSU locale {lang!r} in {label}/{lang}.lproj/nlu.appintents/nlu.lzfse"
                )
            for required_intent in (
                "ConnectToHostIntent",
                "ConnectToGroupIntent",
                "LockHostIntent",
                "SleepHostIntent",
            ):
                if not any(s == required_intent or s.startswith(f"{required_intent}_") for s in fb_strings):
                    errors.append(
                        f"ITMS-90626 missing SSU training intent {required_intent!r} in {label}/{lang}.lproj/nlu.appintents/nlu.lzfse"
                    )
            for required_entity in ("WidgetHostEntity", "WidgetGroupEntity"):
                if required_entity not in fb_set:
                    errors.append(
                        f"ITMS-90626 missing SSU training entity {required_entity!r} in {label}/{lang}.lproj/nlu.appintents/nlu.lzfse"
                    )
            for text in fb_strings:
                remainder = strip_apple_ssu_prefix(lang, text)
                if remainder in apple_ssu_facetime_negatives.get(lang, set()):
                    continue
                hit = find_forbidden_ident(remainder)
                if hit:
                    errors.append(
                        f"ITMS-90626 forbidden Siri Support term {hit!r} in {label}/{lang}.lproj/nlu.appintents/nlu.lzfse: {text!r}"
                    )
                    break


audit_siri_compliance("VetroClient", app_dir, app_doc, True)
audit_siri_compliance("VetroWidgets", widget_dir, widget_doc, False)

if errors:
    sys.exit("\n".join(errors))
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
  local encryption_err=""
  if encryption_err=$(audit_archive_app "$synthetic_app" "$synthetic_app/ThirdPartyNotices.json" 2>&1) ||
    [[ "$encryption_err" != *"missing or invalid ITSAppUsesNonExemptEncryption"* ]]; then
    echo "Expected the archive check to reject a missing encryption declaration, got: $encryption_err" >&2
    exit 1
  fi
  plutil -insert ITSAppUsesNonExemptEncryption -bool YES "$synthetic_app/Info.plist"
  if encryption_err=$(audit_archive_app "$synthetic_app" "$synthetic_app/ThirdPartyNotices.json" 2>&1) ||
    [[ "$encryption_err" != *"ITSAppUsesNonExemptEncryption is true without ITSEncryptionExportComplianceCode"* ]]; then
    echo "Expected the archive check to reject non-exempt encryption without a compliance code, got: $encryption_err" >&2
    exit 1
  fi
  plutil -insert ITSEncryptionExportComplianceCode -string "   " "$synthetic_app/Info.plist"
  if encryption_err=$(audit_archive_app "$synthetic_app" "$synthetic_app/ThirdPartyNotices.json" 2>&1) ||
    [[ "$encryption_err" != *"ITSAppUsesNonExemptEncryption is true without ITSEncryptionExportComplianceCode"* ]]; then
    echo "Expected the archive check to reject a blank compliance code, got: $encryption_err" >&2
    exit 1
  fi
  plutil -replace ITSEncryptionExportComplianceCode -string "00000000-0000-0000-0000-000000000000" "$synthetic_app/Info.plist"
  if encryption_err=$(audit_archive_app "$synthetic_app" "$synthetic_app/ThirdPartyNotices.json" 2>&1) ||
    [[ "$encryption_err" != *"undeclared required-reason API symbol"* ]]; then
    echo "Expected non-exempt encryption with a compliance code to pass the compliance check, got: $encryption_err" >&2
    exit 1
  fi
  plutil -replace ITSAppUsesNonExemptEncryption -bool NO "$synthetic_app/Info.plist"
  if encryption_err=$(audit_archive_app "$synthetic_app" "$synthetic_app/ThirdPartyNotices.json" 2>&1) ||
    [[ "$encryption_err" != *"unexpected ITSEncryptionExportComplianceCode"* ]]; then
    echo "Expected the archive check to reject a compliance code when ITSAppUsesNonExemptEncryption is false, got: $encryption_err" >&2
    exit 1
  fi
  plutil -remove ITSEncryptionExportComplianceCode "$synthetic_app/Info.plist"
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
    local sample_marker=${4:-lobby.trySampleMac}
    local terms_marker=${5:-https://vetro.comonad.co.uk/terms}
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
    "${terms_marker}",
    "https://vetro.comonad.co.uk/privacy",
    "https://vetro.comonad.co.uk/support",
    "legal.termsOfUse",
    "legal.privacyPolicy",
    "${sample_marker}",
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

  build_synthetic_release_probe "" "" 1 "no sample here"
  local missing_sample_err=""
  if missing_sample_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected missing sample Mac negative control to fail" >&2
    exit 1
  fi
  if [[ "$missing_sample_err" != *"missing the sample Mac"* ]]; then
    echo "Expected missing sample Mac error, got: $missing_sample_err" >&2
    exit 1
  fi

  build_synthetic_release_probe ', "https://vetro.comonad.co.uk/terms#cancel"' "" 1 lobby.trySampleMac "https://www.apple.com/legal"
  local wrong_terms_err=""
  if wrong_terms_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected the address to cancel in place of the Terms negative control to fail" >&2
    exit 1
  fi
  if [[ "$wrong_terms_err" != *"missing required Release legal link marker: https://vetro.comonad.co.uk/terms"* ]]; then
    echo "Expected missing Terms address error, got: $wrong_terms_err" >&2
    exit 1
  fi

  build_synthetic_release_probe ', "--vetro-ui-test-black-picture"' "" 0
  local picture_leak_err=""
  if picture_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected leaked test picture negative control to fail" >&2
    exit 1
  fi
  if [[ "$picture_leak_err" != *"forbidden DEBUG test marker"* ]]; then
    echo "Expected forbidden DEBUG test marker error, got: $picture_leak_err" >&2
    exit 1
  fi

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

  local part=""
  local part_leak_err=""
  for part in MicrophonePageView LentMicrophone LongEar MicrophoneBannerView; do
    build_synthetic_release_probe "" "static __attribute__((used, noinline)) int ${part}(void) { return 5; }" 1
    if part_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
      echo "Expected leaked part ${part} negative control to fail" >&2
      exit 1
    fi
    if [[ "$part_leak_err" != *"embeds a part that is not ready: ${part}"* ]]; then
      echo "Expected an unfinished part error for ${part}, got: $part_leak_err" >&2
      exit 1
    fi
  done
  build_synthetic_release_probe "" "" 1
  mkdir -p "$synthetic_app/de.lproj"
  touch "$synthetic_app/de.lproj/WordLine.strings"
  if part_leak_err=$(audit_archive_app "$synthetic_app" "$REPO_ROOT/apps/ClientApple/Resources/ThirdPartyNotices.json" 1 "$synthetic_dsym" 2>&1); then
    echo "Expected leaked part texts negative control to fail" >&2
    exit 1
  fi
  if [[ "$part_leak_err" != *"texts of a part that is not ready"* ]]; then
    echo "Expected an unfinished part text error, got: $part_leak_err" >&2
    exit 1
  fi
  rm "$synthetic_app/de.lproj/WordLine.strings"
  rmdir "$synthetic_app/de.lproj"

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

  local meta_app="$TMP_ROOT/meta_app"
  local meta_widget="$TMP_ROOT/meta_widget"
  python3 - "$meta_app" "$meta_widget" <<'PY'
import json, os, plistlib, sys

meta_app, meta_widget = sys.argv[1:3]
langs = ["en-GB", "zh-Hans", "ja", "ko", "de", "fr", "es", "pt-BR", "it"]
os.makedirs(os.path.join(meta_app, "Metadata.appintents"), exist_ok=True)
os.makedirs(os.path.join(meta_widget, "Metadata.appintents"), exist_ok=True)

app_doc = {
    "actions": {
        "ConnectToHostIntent": {
            "identifier": "ConnectToHostIntent",
            "fullyQualifiedTypeName": "VetroClient.ConnectToHostIntent",
            "supportedModes": 2,
            "authenticationPolicy": 1,
            "isDiscoverable": True,
            "title": {"key": "Connect to a Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Opens Vetro with the screen of a computer.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "ConnectToGroupIntent": {
            "identifier": "ConnectToGroupIntent",
            "fullyQualifiedTypeName": "VetroClient.ConnectToGroupIntent",
            "supportedModes": 2,
            "authenticationPolicy": 1,
            "isDiscoverable": True,
            "title": {"key": "Connect to Device Group", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Opens the computers of a group in Vetro.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "group", "title": {"key": "Device Group", "alternatives": []}}],
        },
        "LaunchVetroControlIntent": {
            "identifier": "LaunchVetroControlIntent",
            "fullyQualifiedTypeName": "VetroClient.LaunchVetroControlIntent",
            "supportedModes": 2,
            "authenticationPolicy": 1,
            "isDiscoverable": False,
            "title": {"key": "Connect to a Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Opens Vetro with the screen of a computer.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "LockHostIntent": {
            "identifier": "LockHostIntent",
            "fullyQualifiedTypeName": "VetroClient.LockHostIntent",
            "supportedModes": 1,
            "authenticationPolicy": 1,
            "isDiscoverable": True,
            "title": {"key": "Lock Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Locks a computer and does not open Vetro.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "SleepHostIntent": {
            "identifier": "SleepHostIntent",
            "fullyQualifiedTypeName": "VetroClient.SleepHostIntent",
            "supportedModes": 1,
            "authenticationPolicy": 1,
            "isDiscoverable": True,
            "title": {"key": "Sleep Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Puts a computer to sleep and does not open Vetro.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "RunHostPowerControlIntent": {
            "identifier": "RunHostPowerControlIntent",
            "fullyQualifiedTypeName": "VetroClient.RunHostPowerControlIntent",
            "supportedModes": 2,
            "authenticationPolicy": 1,
            "isDiscoverable": False,
            "title": {"key": "Lock or Sleep a Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Opens Vetro, then locks a computer or puts it to sleep.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [
                {"name": "host", "title": {"key": "Computer", "alternatives": []}},
                {"name": "action", "title": {"key": "Power Action", "alternatives": []}},
            ],
        },
    },
    "autoShortcuts": [
        {
            "actionIdentifier": "ConnectToHostIntent",
            "shortTitle": {"key": "Connect to a Computer", "alternatives": []},
            "phraseTemplates": [
                {"key": "Connect to ${host} in ${applicationName}", "alternatives": []},
                {"key": "Open ${host} with ${applicationName}", "alternatives": []},
            ],
        },
        {
            "actionIdentifier": "ConnectToGroupIntent",
            "shortTitle": {"key": "Connect to Group", "alternatives": []},
            "phraseTemplates": [
                {"key": "Connect to ${group} in ${applicationName}", "alternatives": []},
                {"key": "Open ${group} with ${applicationName}", "alternatives": []},
            ],
        },
        {
            "actionIdentifier": "LockHostIntent",
            "shortTitle": {"key": "Lock Computer", "alternatives": []},
            "phraseTemplates": [
                {"key": "Lock ${host} in ${applicationName}", "alternatives": []},
            ],
        },
        {
            "actionIdentifier": "SleepHostIntent",
            "shortTitle": {"key": "Sleep Computer", "alternatives": []},
            "phraseTemplates": [
                {"key": "Sleep ${host} in ${applicationName}", "alternatives": []},
            ],
        },
    ],
    "entities": {
        "WidgetHostEntity": {
            "typeName": "WidgetHostEntity",
            "fullyQualifiedTypeName": "VetroClient.WidgetHostEntity",
            "displayTypeName": {"key": "Computer", "alternatives": []},
            "numericFormatTypeName": {"key": "Computer", "alternatives": []},
        },
        "WidgetGroupEntity": {
            "typeName": "WidgetGroupEntity",
            "fullyQualifiedTypeName": "VetroClient.WidgetGroupEntity",
            "displayTypeName": {"key": "Device Group", "alternatives": []},
            "numericFormatTypeName": {"key": "Device Group", "alternatives": []},
        },
    },
    "enums": {
        "HostPowerControlAction": {
            "typeName": "HostPowerControlAction",
            "displayTypeName": {"key": "Power Action", "alternatives": []},
            "cases": [
                {"displayRepresentation": {"title": {"key": "Lock", "alternatives": []}}},
                {"displayRepresentation": {"title": {"key": "Sleep", "alternatives": []}}},
            ],
        }
    },
}
widget_doc = {
    "actions": {
        "LaunchVetroControlIntent": {
            "identifier": "LaunchVetroControlIntent",
            "fullyQualifiedTypeName": "VetroWidgets.LaunchVetroControlIntent",
            "supportedModes": 2,
            "authenticationPolicy": 1,
            "isDiscoverable": False,
            "title": {"key": "Connect to a Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Opens Vetro with the screen of a computer.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "RunHostPowerControlIntent": {
            "identifier": "RunHostPowerControlIntent",
            "fullyQualifiedTypeName": "VetroWidgets.RunHostPowerControlIntent",
            "supportedModes": 2,
            "authenticationPolicy": 1,
            "isDiscoverable": False,
            "title": {"key": "Lock or Sleep a Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Opens Vetro, then locks a computer or puts it to sleep.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [
                {"name": "host", "title": {"key": "Computer", "alternatives": []}},
                {"name": "action", "title": {"key": "Power Action", "alternatives": []}},
            ],
        },
        "VetroHostWidgetConfiguration": {
            "identifier": "VetroHostWidgetConfiguration",
            "fullyQualifiedTypeName": "VetroWidgets.VetroHostWidgetConfiguration",
            "title": {"key": "Paired Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Choose the computer that this widget opens.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "VetroControlCenterConfiguration": {
            "identifier": "VetroControlCenterConfiguration",
            "fullyQualifiedTypeName": "VetroWidgets.VetroControlCenterConfiguration",
            "title": {"key": "Vetro Quick Connect", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Choose the computer that this control opens.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [{"name": "host", "title": {"key": "Computer", "alternatives": []}}],
        },
        "VetroControlCenterPowerConfiguration": {
            "identifier": "VetroControlCenterPowerConfiguration",
            "fullyQualifiedTypeName": "VetroWidgets.VetroControlCenterPowerConfiguration",
            "title": {"key": "Lock or Sleep a Computer", "alternatives": []},
            "descriptionMetadata": {
                "descriptionText": {"key": "Choose a paired computer, then Lock or Sleep.", "alternatives": []},
                "searchKeywords": [],
            },
            "parameters": [
                {"name": "host", "title": {"key": "Computer", "alternatives": []}},
                {"name": "action", "title": {"key": "Power Action", "alternatives": []}},
            ],
        },
    },
    "autoShortcuts": [],
    "entities": {
        "WidgetHostEntity": {
            "typeName": "WidgetHostEntity",
            "fullyQualifiedTypeName": "VetroWidgets.WidgetHostEntity",
            "displayTypeName": {"key": "Computer", "alternatives": []},
            "numericFormatTypeName": {"key": "Computer", "alternatives": []},
        }
    },
    "enums": {
        "HostPowerControlAction": {
            "typeName": "HostPowerControlAction",
            "displayTypeName": {"key": "Power Action", "alternatives": []},
            "cases": [
                {"displayRepresentation": {"title": {"key": "Lock", "alternatives": []}}},
                {"displayRepresentation": {"title": {"key": "Sleep", "alternatives": []}}},
            ],
        }
    },
}
with open(os.path.join(meta_app, "Metadata.appintents", "extract.actionsdata"), "w", encoding="utf-8") as f:
    json.dump(app_doc, f)
with open(os.path.join(meta_widget, "Metadata.appintents", "extract.actionsdata"), "w", encoding="utf-8") as f:
    json.dump(widget_doc, f)

base_loc = {
    "Connect to a Computer": "Connect to a Computer",
    "Connect to Device Group": "Connect to Device Group",
    "Connect to Group": "Connect to Group",
    "Device Group": "Device Group",
    "Computer": "Computer",
    "Lock or Sleep a Computer": "Lock or Sleep a Computer",
    "Lock": "Lock",
    "Lock Computer": "Lock Computer",
    "Power Action": "Power Action",
    "Sleep": "Sleep",
    "Sleep Computer": "Sleep Computer",
    "Opens Vetro with the screen of a computer.": "Opens Vetro with the screen of a computer.",
    "Locks a computer and does not open Vetro.": "Locks a computer and does not open Vetro.",
    "Opens Vetro, then locks a computer or puts it to sleep.": "Opens Vetro, then locks a computer or puts it to sleep.",
    "Opens Vetro with the screen of a computer.": "Opens Vetro with the screen of a computer.",
    "Opens the computers of a group in Vetro.": "Opens the computers of a group in Vetro.",
    "Puts a computer to sleep and does not open Vetro.": "Puts a computer to sleep and does not open Vetro.",
    "Paired Computer": "Paired Computer",
    "Choose the computer that this widget opens.": "Choose the computer that this widget opens.",
    "Choose a paired computer, then Lock or Sleep.": "Choose a paired computer, then Lock or Sleep.",
    "Vetro Quick Connect": "Vetro Quick Connect",
    "Choose the computer that this control opens.": "Choose the computer that this control opens.",
}
base_shortcuts = {
    "Connect to ${host} in ${applicationName}": "Connect to ${host} in ${applicationName}",
    "Open ${host} with ${applicationName}": "Open ${host} with ${applicationName}",
    "Connect to ${group} in ${applicationName}": "Connect to ${group} in ${applicationName}",
    "Open ${group} with ${applicationName}": "Open ${group} with ${applicationName}",
    "Lock ${host} in ${applicationName}": "Lock ${host} in ${applicationName}",
    "Sleep ${host} in ${applicationName}": "Sleep ${host} in ${applicationName}",
}
for lang in langs:
    app_lproj = os.path.join(meta_app, f"{lang}.lproj")
    widget_lproj = os.path.join(meta_widget, f"{lang}.lproj")
    os.makedirs(app_lproj, exist_ok=True)
    os.makedirs(widget_lproj, exist_ok=True)
    with open(os.path.join(app_lproj, "Localizable.strings"), "wb") as f:
        plistlib.dump(base_loc, f, fmt=plistlib.FMT_BINARY)
    with open(os.path.join(app_lproj, "AppShortcuts.strings"), "wb") as f:
        plistlib.dump(base_shortcuts, f, fmt=plistlib.FMT_BINARY)
    with open(os.path.join(widget_lproj, "Localizable.strings"), "wb") as f:
        plistlib.dump(base_loc, f, fmt=plistlib.FMT_BINARY)

ssu_lines = [
    "apiVersion: ssu/v1",
    "nlu:",
    "  shortcuts:",
    "    bundleIdentifier: uk.co.comonad.vetro.client",
    "    intents:",
]
for intent_name, title, entity in (
    ("ConnectToHostIntent_0", "Connect to a Computer", "WidgetHostEntity"),
    ("ConnectToGroupIntent_1", "Connect to Device Group", "WidgetGroupEntity"),
    ("LockHostIntent_2", "Lock Computer", "WidgetHostEntity"),
    ("SleepHostIntent_3", "Sleep Computer", "WidgetHostEntity"),
):
    ssu_lines.extend([
        "    - metadata:",
        f"        name: {intent_name}",
        f"        title: {title}",
        "      corpuses:",
        "        training:",
    ])
    for lang in langs:
        ssu_lines.extend([
            f"        - locale: {lang}",
            "          utterances:",
            f"          - Connect to ${{{entity}}} in ${{+applicationName}}",
            f"          - Open ${{{entity}}} with ${{+applicationName}}",
        ])
with open(os.path.join(meta_app, "Metadata.appintents", "root.ssu.yaml"), "w", encoding="utf-8") as f:
    f.write("\n".join(ssu_lines) + "\n")
PY
  audit_app_intents_metadata "$meta_app" "$meta_widget"

  local dup_widget="$TMP_ROOT/meta_widget_dup"
  cp -R "$meta_widget" "$dup_widget"
  python3 - "$dup_widget/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["actions"]["ConnectToHostIntent"] = {"supportedModes": 2, "isDiscoverable": True}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local meta_err=""
  if meta_err=$(audit_app_intents_metadata "$meta_app" "$dup_widget" 2>&1); then
    echo "Expected duplicate ConnectToHostIntent in VetroWidgets metadata to fail" >&2
    exit 1
  fi
  if [[ "$meta_err" != *"must not duplicate"* ]]; then
    echo "Expected duplicate shortcut intent error, got: $meta_err" >&2
    exit 1
  fi

  local open_widget="$TMP_ROOT/meta_widget_no_unlock"
  cp -R "$meta_widget" "$open_widget"
  python3 - "$open_widget/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["actions"]["LaunchVetroControlIntent"]["authenticationPolicy"] = 0
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local open_widget_err=""
  if open_widget_err=$(audit_app_intents_metadata "$meta_app" "$open_widget" 2>&1); then
    echo "Expected Control Center launch with no unlock negative control to fail" >&2
    exit 1
  fi
  if [[ "$open_widget_err" != *"LaunchVetroControlIntent must require authentication"* ]]; then
    echo "Expected missing unlock error, got: $open_widget_err" >&2
    exit 1
  fi

  local wake_app="$TMP_ROOT/meta_app_wake"
  cp -R "$meta_app" "$wake_app"
  python3 - "$wake_app/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["actions"]["WakeHostIntent"] = {**doc["actions"]["SleepHostIntent"], "identifier": "WakeHostIntent"}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local wake_err=""
  if wake_err=$(audit_app_intents_metadata "$wake_app" "$meta_widget" 2>&1); then
    echo "Expected Wake Computer negative control to fail" >&2
    exit 1
  fi
  if [[ "$wake_err" != *"must not offer Wake Computer without the multicast entitlement"* ]]; then
    echo "Expected Wake Computer error, got: $wake_err" >&2
    exit 1
  fi

  local itms_desc_app="$TMP_ROOT/meta_app_itms_desc"
  cp -R "$meta_app" "$itms_desc_app"
  python3 - "$itms_desc_app/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["actions"]["ConnectToHostIntent"]["descriptionMetadata"]["descriptionText"]["key"] = "Open Vetro and connect to a paired Mac."
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_desc_err=""
  if itms_desc_err=$(audit_app_intents_metadata "$itms_desc_app" "$meta_widget" 2>&1); then
    echo "Expected ITMS-90626 Mac description negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_desc_err" != *"ITMS-90626 forbidden Siri Support term 'Mac'"* ]]; then
    echo "Expected ITMS-90626 Mac description error, got: $itms_desc_err" >&2
    exit 1
  fi

  local itms_sc_app="$TMP_ROOT/meta_app_itms_sc"
  cp -R "$meta_app" "$itms_sc_app"
  python3 - "$itms_sc_app/zh-Hans.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Connect to ${host} in ${applicationName}"] = "在${applicationName}中连接到${mac}"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_sc_err=""
  if itms_sc_err=$(audit_app_intents_metadata "$itms_sc_app" "$meta_widget" 2>&1); then
    echo "Expected ITMS-90626 AppShortcuts placeholder negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_sc_err" != *"ITMS-90626 forbidden Siri Support term 'mac'"* ]]; then
    echo "Expected ITMS-90626 AppShortcuts mac placeholder error, got: $itms_sc_err" >&2
    exit 1
  fi

  local itms_cjk_widget="$TMP_ROOT/meta_widget_itms_cjk"
  cp -R "$meta_widget" "$itms_cjk_widget"
  python3 - "$itms_cjk_widget/ja.lproj/Localizable.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Opens Vetro with the screen of a computer."] = "ペアリング済みのMacに接続します。"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_cjk_err=""
  if itms_cjk_err=$(audit_app_intents_metadata "$meta_app" "$itms_cjk_widget" 2>&1); then
    echo "Expected ITMS-90626 CJK-adjacent Mac widget localization negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_cjk_err" != *"ITMS-90626 forbidden Siri Support term 'Mac'"* ]]; then
    echo "Expected ITMS-90626 CJK-adjacent Mac error, got: $itms_cjk_err" >&2
    exit 1
  fi

  local itms_missing_host_app="$TMP_ROOT/meta_app_missing_host_ph"
  cp -R "$meta_app" "$itms_missing_host_app"
  python3 - "$itms_missing_host_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Connect to ${host} in ${applicationName}"] = "Mit Host in ${applicationName} verbinden"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_missing_host_err=""
  if itms_missing_host_err=$(audit_app_intents_metadata "$itms_missing_host_app" "$meta_widget" 2>&1); then
    echo "Expected missing host placeholder negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_host_err" != *"ITMS-90626 placeholder mismatch"* ]]; then
    echo "Expected ITMS-90626 placeholder mismatch error for missing host, got: $itms_missing_host_err" >&2
    exit 1
  fi

  local itms_missing_appname_app="$TMP_ROOT/meta_app_missing_appname_ph"
  cp -R "$meta_app" "$itms_missing_appname_app"
  python3 - "$itms_missing_appname_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Open ${host} with ${applicationName}"] = "${host} öffnen"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_missing_appname_err=""
  if itms_missing_appname_err=$(audit_app_intents_metadata "$itms_missing_appname_app" "$meta_widget" 2>&1); then
    echo "Expected missing applicationName placeholder negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_appname_err" != *"ITMS-90626 placeholder mismatch"* ]]; then
    echo "Expected ITMS-90626 placeholder mismatch error for missing applicationName, got: $itms_missing_appname_err" >&2
    exit 1
  fi

  local itms_empty_sc_app="$TMP_ROOT/meta_app_empty_autoshortcuts"
  cp -R "$meta_app" "$itms_empty_sc_app"
  python3 - "$itms_empty_sc_app/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["autoShortcuts"] = []
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_empty_sc_err=""
  if itms_empty_sc_err=$(audit_app_intents_metadata "$itms_empty_sc_app" "$meta_widget" 2>&1); then
    echo "Expected empty autoShortcuts negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_empty_sc_err" != *"ITMS-90626 missing autoShortcuts entry for ConnectToHostIntent"* ]]; then
    echo "Expected ITMS-90626 missing autoShortcuts entry error, got: $itms_empty_sc_err" >&2
    exit 1
  fi

  local itms_missing_tpl_app="$TMP_ROOT/meta_app_missing_phrase_tpl"
  cp -R "$meta_app" "$itms_missing_tpl_app"
  python3 - "$itms_missing_tpl_app/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["autoShortcuts"][0]["phraseTemplates"] = [doc["autoShortcuts"][0]["phraseTemplates"][0]]
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_missing_tpl_err=""
  if itms_missing_tpl_err=$(audit_app_intents_metadata "$itms_missing_tpl_app" "$meta_widget" 2>&1); then
    echo "Expected missing autoShortcuts phrase template negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_tpl_err" != *"ITMS-90626 missing autoShortcuts phrase template(s) for ConnectToHostIntent"* ]]; then
    echo "Expected ITMS-90626 missing phrase template error, got: $itms_missing_tpl_err" >&2
    exit 1
  fi

  local itms_macbook_widget="$TMP_ROOT/meta_widget_itms_macbook"
  cp -R "$meta_widget" "$itms_macbook_widget"
  python3 - "$itms_macbook_widget/ja.lproj/Localizable.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Opens Vetro with the screen of a computer."] = "ペアリング済みのMacBookに接続します。"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_macbook_err=""
  if itms_macbook_err=$(audit_app_intents_metadata "$meta_app" "$itms_macbook_widget" 2>&1); then
    echo "Expected ITMS-90626 MacBook widget localization negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_macbook_err" != *"ITMS-90626 forbidden Siri Support term 'MacBook'"* ]]; then
    echo "Expected ITMS-90626 MacBook widget error, got: $itms_macbook_err" >&2
    exit 1
  fi

  local itms_imac_app="$TMP_ROOT/meta_app_itms_imac"
  cp -R "$meta_app" "$itms_imac_app"
  python3 - "$itms_imac_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Open ${host} with ${applicationName}"] = "iMac ${host} mit ${applicationName} öffnen"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_imac_err=""
  if itms_imac_err=$(audit_app_intents_metadata "$itms_imac_app" "$meta_widget" 2>&1); then
    echo "Expected ITMS-90626 iMac shortcut negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_imac_err" != *"ITMS-90626 forbidden Siri Support term 'iMac'"* ]]; then
    echo "Expected ITMS-90626 iMac shortcut error, got: $itms_imac_err" >&2
    exit 1
  fi

  local itms_cross_action_app="$TMP_ROOT/meta_app_cross_action_phrase"
  cp -R "$meta_app" "$itms_cross_action_app"
  python3 - "$itms_cross_action_app/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["autoShortcuts"] = [doc["autoShortcuts"][1], doc["autoShortcuts"][0]]
doc["autoShortcuts"][0]["phraseTemplates"].append(
    {"key": "Connect to ${host} in ${applicationName}", "alternatives": []}
)
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_cross_action_err=""
  if itms_cross_action_err=$(audit_app_intents_metadata "$itms_cross_action_app" "$meta_widget" 2>&1); then
    echo "Expected cross-action Host phrase on Group action negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_cross_action_err" != *"ConnectToGroupIntent"* ]] || [[ "$itms_cross_action_err" != *"unknown placeholder"* ]]; then
    echo "Expected ConnectToGroupIntent unknown placeholder error, got: $itms_cross_action_err" >&2
    exit 1
  fi

  local itms_malformed_ph_app="$TMP_ROOT/meta_app_malformed_ph"
  cp -R "$meta_app" "$itms_malformed_ph_app"
  python3 - "$itms_malformed_ph_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Open ${host} with ${applicationName}"] = "Open ${host} ${host-name} with ${applicationName}"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_malformed_ph_err=""
  if itms_malformed_ph_err=$(audit_app_intents_metadata "$itms_malformed_ph_app" "$meta_widget" 2>&1); then
    echo "Expected malformed placeholder negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_malformed_ph_err" != *"ITMS-90626 malformed placeholder"* ]]; then
    echo "Expected ITMS-90626 malformed placeholder error, got: $itms_malformed_ph_err" >&2
    exit 1
  fi

  local itms_unreg_app="$TMP_ROOT/meta_app_unreg_no_appname"
  cp -R "$meta_app" "$itms_unreg_app"
  python3 - "$itms_unreg_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    doc = plistlib.load(f)
doc["Launch ${host}"] = "Launch ${host}"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_unreg_err=""
  if itms_unreg_err=$(audit_app_intents_metadata "$itms_unreg_app" "$meta_widget" 2>&1); then
    echo "Expected unregistered phrase without applicationName negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_unreg_err" != *"must contain exactly one applicationName placeholder"* ]]; then
    echo "Expected applicationName placeholder error for unregistered phrase, got: $itms_unreg_err" >&2
    exit 1
  fi

  local itms_missing_short_title_app="$TMP_ROOT/meta_app_missing_short_title"
  cp -R "$meta_app" "$itms_missing_short_title_app"
  python3 - "$itms_missing_short_title_app/Metadata.appintents/extract.actionsdata" "$itms_missing_short_title_app/ja.lproj/Localizable.strings" <<'PY'
import json, plistlib, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
del doc["autoShortcuts"][1]["shortTitle"]
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
with open(sys.argv[2], "rb") as f:
    loc = plistlib.load(f)
loc.pop("Connect to Group", None)
with open(sys.argv[2], "wb") as f:
    plistlib.dump(loc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_missing_short_title_err=""
  if itms_missing_short_title_err=$(audit_app_intents_metadata "$itms_missing_short_title_app" "$meta_widget" 2>&1); then
    echo "Expected missing autoShortcut shortTitle negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_short_title_err" != *"ITMS-90626 missing required localized resource key at VetroClient.autoShortcuts[1].shortTitle"* ]]; then
    echo "Expected missing required localized resource key error, got: $itms_missing_short_title_err" >&2
    exit 1
  fi

  local itms_missing_widget_cfg="$TMP_ROOT/meta_widget_missing_cfg"
  cp -R "$meta_widget" "$itms_missing_widget_cfg"
  python3 - "$itms_missing_widget_cfg/Metadata.appintents/extract.actionsdata" "$itms_missing_widget_cfg/ja.lproj/Localizable.strings" <<'PY'
import json, plistlib, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
del doc["actions"]["VetroHostWidgetConfiguration"]
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
with open(sys.argv[2], "rb") as f:
    loc = plistlib.load(f)
loc.pop("Paired Computer", None)
with open(sys.argv[2], "wb") as f:
    plistlib.dump(loc, f, fmt=plistlib.FMT_BINARY)
PY
  local itms_missing_widget_cfg_err=""
  if itms_missing_widget_cfg_err=$(audit_app_intents_metadata "$meta_app" "$itms_missing_widget_cfg" 2>&1); then
    echo "Expected missing VetroHostWidgetConfiguration negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_widget_cfg_err" != *"VetroWidgets missing expected App Intent metadata: VetroHostWidgetConfiguration"* ]]; then
    echo "Expected missing VetroHostWidgetConfiguration error, got: $itms_missing_widget_cfg_err" >&2
    exit 1
  fi

  local itms_missing_entity="$TMP_ROOT/meta_widget_missing_entity"
  cp -R "$meta_widget" "$itms_missing_entity"
  python3 - "$itms_missing_entity/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
del doc["entities"]["WidgetHostEntity"]
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_missing_entity_err=""
  if itms_missing_entity_err=$(audit_app_intents_metadata "$meta_app" "$itms_missing_entity" 2>&1); then
    echo "Expected missing WidgetHostEntity negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_entity_err" != *"VetroWidgets missing expected App Entity metadata: WidgetHostEntity"* ]]; then
    echo "Expected missing WidgetHostEntity error, got: $itms_missing_entity_err" >&2
    exit 1
  fi

  local itms_missing_ssu_app="$TMP_ROOT/meta_app_missing_ssu"
  cp -R "$meta_app" "$itms_missing_ssu_app"
  rm -f "$itms_missing_ssu_app/Metadata.appintents/root.ssu.yaml"
  local itms_missing_ssu_err=""
  if itms_missing_ssu_err=$(audit_app_intents_metadata "$itms_missing_ssu_app" "$meta_widget" 2>&1); then
    echo "Expected missing root.ssu.yaml negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_missing_ssu_err" != *"ITMS-90626 missing SSU training artifacts"* ]]; then
    echo "Expected missing SSU training artifacts error, got: $itms_missing_ssu_err" >&2
    exit 1
  fi

  local itms_nlu_app="$TMP_ROOT/meta_app_nlu_lzfse"
  cp -R "$meta_app" "$itms_nlu_app"
  rm -f "$itms_nlu_app/Metadata.appintents/root.ssu.yaml"
  python3 - "$itms_nlu_app" <<'PY'
import os, struct, subprocess, sys
app_dir = sys.argv[1]
langs = ["en-GB", "zh-Hans", "ja", "ko", "de", "fr", "es", "pt-BR", "it"]
def pack_fb(items):
    return b"".join(struct.pack("<I", len(s.encode("utf-8"))) + s.encode("utf-8") + b"\x00" for s in items)
for lang in langs:
    nlu_dir = os.path.join(app_dir, f"{lang}.lproj", "nlu.appintents")
    os.makedirs(nlu_dir, exist_ok=True)
    items = [
        "ConnectToHostIntent_0",
        "WidgetHostEntity",
        "ConnectToGroupIntent_1",
        "WidgetGroupEntity",
        "LockHostIntent_2",
        "SleepHostIntent_3",
        lang,
        "Open Host with Vetro",
    ]
    if lang == "ja":
        items.append("Siri Vetro FaceTime")
    subprocess.run(
        ["/usr/bin/compression_tool", "-encode", "-a", "lzfse", "-o", os.path.join(nlu_dir, "nlu.lzfse")],
        input=pack_fb(items),
        check=True,
    )
PY
  audit_app_intents_metadata "$itms_nlu_app" "$meta_widget"

  local itms_nlu_wrong_locale="$TMP_ROOT/meta_app_nlu_wrong_locale"
  cp -R "$itms_nlu_app" "$itms_nlu_wrong_locale"
  cp "$itms_nlu_wrong_locale/ja.lproj/nlu.appintents/nlu.lzfse" "$itms_nlu_wrong_locale/it.lproj/nlu.appintents/nlu.lzfse"
  local itms_nlu_wrong_locale_err=""
  if itms_nlu_wrong_locale_err=$(audit_app_intents_metadata "$itms_nlu_wrong_locale" "$meta_widget" 2>&1); then
    echo "Expected Japanese nlu.lzfse copied into Italian lproj to fail" >&2
    exit 1
  fi
  if [[ "$itms_nlu_wrong_locale_err" != *"ITMS-90626 missing SSU locale 'it' in VetroClient/it.lproj/nlu.appintents/nlu.lzfse"* ]]; then
    echo "Expected missing SSU locale 'it' error, got: $itms_nlu_wrong_locale_err" >&2
    exit 1
  fi

  local itms_nlu_missing_ja="$TMP_ROOT/meta_app_nlu_missing_ja"
  cp -R "$itms_nlu_app" "$itms_nlu_missing_ja"
  rm -rf "$itms_nlu_missing_ja/ja.lproj/nlu.appintents"
  local itms_nlu_missing_err=""
  if itms_nlu_missing_err=$(audit_app_intents_metadata "$itms_nlu_missing_ja" "$meta_widget" 2>&1); then
    echo "Expected missing ja nlu.lzfse negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_nlu_missing_err" != *"ITMS-90626 missing VetroClient/ja.lproj/nlu.appintents/nlu.lzfse"* ]]; then
    echo "Expected missing ja nlu.lzfse error, got: $itms_nlu_missing_err" >&2
    exit 1
  fi

  local itms_nlu_mac="$TMP_ROOT/meta_app_nlu_mac"
  cp -R "$itms_nlu_app" "$itms_nlu_mac"
  python3 - "$itms_nlu_mac/ja.lproj/nlu.appintents/nlu.lzfse" <<'PY'
import struct, subprocess, sys
items = ["ConnectToHostIntent_0", "WidgetHostEntity", "ConnectToGroupIntent_1", "WidgetGroupEntity", "LockHostIntent_2", "SleepHostIntent_3", "ja", "ペアリング済みのMacに接続"]
payload = b"".join(struct.pack("<I", len(s.encode("utf-8"))) + s.encode("utf-8") + b"\x00" for s in items)
subprocess.run(
    ["/usr/bin/compression_tool", "-encode", "-a", "lzfse", "-o", sys.argv[1]],
    input=payload,
    check=True,
)
PY
  local itms_nlu_mac_err=""
  if itms_nlu_mac_err=$(audit_app_intents_metadata "$itms_nlu_mac" "$meta_widget" 2>&1); then
    echo "Expected Mac inside ja nlu.lzfse negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_nlu_mac_err" != *"ITMS-90626 forbidden Siri Support term 'Mac'"* ]]; then
    echo "Expected ITMS-90626 Mac error in nlu.lzfse, got: $itms_nlu_mac_err" >&2
    exit 1
  fi

  local itms_nlu_siri="$TMP_ROOT/meta_app_nlu_siri"
  cp -R "$itms_nlu_app" "$itms_nlu_siri"
  python3 - "$itms_nlu_siri/en-GB.lproj/nlu.appintents/nlu.lzfse" <<'PY'
import struct, subprocess, sys
items = ["ConnectToHostIntent_0", "WidgetHostEntity", "ConnectToGroupIntent_1", "WidgetGroupEntity", "LockHostIntent_2", "SleepHostIntent_3", "en-GB", "Open Siri with Vetro"]
payload = b"".join(struct.pack("<I", len(s.encode("utf-8"))) + s.encode("utf-8") + b"\x00" for s in items)
subprocess.run(
    ["/usr/bin/compression_tool", "-encode", "-a", "lzfse", "-o", sys.argv[1]],
    input=payload,
    check=True,
)
PY
  local itms_nlu_siri_err=""
  if itms_nlu_siri_err=$(audit_app_intents_metadata "$itms_nlu_siri" "$meta_widget" 2>&1); then
    echo "Expected Open Siri with Vetro inside nlu.lzfse negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_nlu_siri_err" != *"ITMS-90626 forbidden Siri Support term 'Siri'"* ]]; then
    echo "Expected ITMS-90626 Siri error in nlu.lzfse, got: $itms_nlu_siri_err" >&2
    exit 1
  fi

  local itms_nlu_facetime="$TMP_ROOT/meta_app_nlu_facetime"
  cp -R "$itms_nlu_app" "$itms_nlu_facetime"
  python3 - "$itms_nlu_facetime/ja.lproj/nlu.appintents/nlu.lzfse" <<'PY'
import struct, subprocess, sys
items = ["ConnectToHostIntent_0", "WidgetHostEntity", "ConnectToGroupIntent_1", "WidgetGroupEntity", "LockHostIntent_2", "SleepHostIntent_3", "ja", "Open FaceTime with Vetro"]
payload = b"".join(struct.pack("<I", len(s.encode("utf-8"))) + s.encode("utf-8") + b"\x00" for s in items)
subprocess.run(
    ["/usr/bin/compression_tool", "-encode", "-a", "lzfse", "-o", sys.argv[1]],
    input=payload,
    check=True,
)
PY
  local itms_nlu_facetime_err=""
  if itms_nlu_facetime_err=$(audit_app_intents_metadata "$itms_nlu_facetime" "$meta_widget" 2>&1); then
    echo "Expected Open FaceTime with Vetro inside nlu.lzfse negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_nlu_facetime_err" != *"ITMS-90626 forbidden Siri Support term 'FaceTime'"* ]]; then
    echo "Expected ITMS-90626 FaceTime error in nlu.lzfse, got: $itms_nlu_facetime_err" >&2
    exit 1
  fi

  local itms_nlu_nbsp="$TMP_ROOT/meta_app_nlu_nbsp"
  cp -R "$itms_nlu_app" "$itms_nlu_nbsp"
  python3 - "$itms_nlu_nbsp/en-GB.lproj/nlu.appintents/nlu.lzfse" <<'PY'
import struct, subprocess, sys
items = ["ConnectToHostIntent_0", "WidgetHostEntity", "ConnectToGroupIntent_1", "WidgetGroupEntity", "LockHostIntent_2", "SleepHostIntent_3", "en-GB", "Open Mac\u00a0via Vetro"]
payload = b"".join(struct.pack("<I", len(s.encode("utf-8"))) + s.encode("utf-8") + b"\x00" for s in items)
subprocess.run(
    ["/usr/bin/compression_tool", "-encode", "-a", "lzfse", "-o", sys.argv[1]],
    input=payload,
    check=True,
)
PY
  local itms_nlu_nbsp_err=""
  if itms_nlu_nbsp_err=$(audit_app_intents_metadata "$itms_nlu_nbsp" "$meta_widget" 2>&1); then
    echo "Expected U+00A0 Mac phrase inside nlu.lzfse negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_nlu_nbsp_err" != *"ITMS-90626 forbidden Siri Support term 'Mac'"* ]]; then
    echo "Expected ITMS-90626 Mac error for U+00A0 phrase in nlu.lzfse, got: $itms_nlu_nbsp_err" >&2
    exit 1
  fi

  local itms_empty_ssu_app="$TMP_ROOT/meta_app_empty_ssu"
  cp -R "$meta_app" "$itms_empty_ssu_app"
  cat > "$itms_empty_ssu_app/Metadata.appintents/root.ssu.yaml" <<'YAML'
apiVersion: ssu/v1
nlu:
  shortcuts:
    bundleIdentifier: uk.co.comonad.vetro.client
    intents: []
YAML
  local itms_empty_ssu_err=""
  if itms_empty_ssu_err=$(audit_app_intents_metadata "$itms_empty_ssu_app" "$meta_widget" 2>&1); then
    echo "Expected empty root.ssu.yaml training data negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_empty_ssu_err" != *"ITMS-90626 missing SSU training intent ConnectToHostIntent"* ]]; then
    echo "Expected missing SSU training intent error, got: $itms_empty_ssu_err" >&2
    exit 1
  fi

  local itms_iphone_ident="$TMP_ROOT/meta_widget_iphone_ident"
  cp -R "$meta_widget" "$itms_iphone_ident"
  python3 - "$itms_iphone_ident/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["actions"]["LaunchVetroControlIntent"]["parameters"][0]["name"] = "iPhoneHost"
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_iphone_err=""
  if itms_iphone_err=$(audit_app_intents_metadata "$meta_app" "$itms_iphone_ident" 2>&1); then
    echo "Expected iPhoneHost identifier negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_iphone_err" != *"ITMS-90626 forbidden Siri Support identifier term 'iPhone'"* ]]; then
    echo "Expected ITMS-90626 iPhone identifier error, got: $itms_iphone_err" >&2
    exit 1
  fi

  local itms_ipad_ident="$TMP_ROOT/meta_widget_ipad_ident"
  cp -R "$meta_widget" "$itms_ipad_ident"
  python3 - "$itms_ipad_ident/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    doc = json.load(f)
doc["actions"]["LaunchVetroControlIntent"]["parameters"][0]["name"] = "iPadHost"
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(doc, f)
PY
  local itms_ipad_err=""
  if itms_ipad_err=$(audit_app_intents_metadata "$meta_app" "$itms_ipad_ident" 2>&1); then
    echo "Expected iPadHost identifier negative control to fail" >&2
    exit 1
  fi
  if [[ "$itms_ipad_err" != *"ITMS-90626 forbidden Siri Support identifier term 'iPad'"* ]]; then
    echo "Expected ITMS-90626 iPad identifier error, got: $itms_ipad_err" >&2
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
    [ -n "${VETRO_HAS_PROJECT:-}" ] || xcodegen generate --project apps --quiet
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
