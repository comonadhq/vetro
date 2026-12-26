#!/usr/bin/env bash
# [control:client-localization-export]
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
cd "$REPO_ROOT"

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-client-l10n-check.XXXXXX")
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

audit_app_bundle() {
  local app_dir=$1
  local catalog_path=${2:-$REPO_ROOT/apps/ClientApple/Localizable.xcstrings}
  local widget_catalog_path=${3:-$REPO_ROOT/apps/ClientApple/Widgets/Localizable.xcstrings}
  local shortcuts_catalog_path=${4:-$REPO_ROOT/apps/ClientApple/AppShortcuts.xcstrings}

  python3 - "$app_dir" "$catalog_path" "$widget_catalog_path" "$shortcuts_catalog_path" <<'PY'
from collections import Counter
import json, os, plistlib, re, subprocess, sys

app_dir, catalog_path, widget_catalog_path, shortcuts_catalog_path = sys.argv[1:5]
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
non_cjk_langs = {"en-GB", "de", "es", "fr", "it", "pt-BR"}
required_usage_keys = {
    "NSCameraUsageDescription",
    "NSFaceIDUsageDescription",
    "NSLocalNetworkUsageDescription",
    "NSMicrophoneUsageDescription",
}
client_intent_keys = {
    "Connect to a Computer",
    "Connect to Device Group",
    "Connect to Group",
    "Device Group",
    "Computer",
    "Lock or Sleep a Computer",
    "Lock",
    "Lock Computer",
    "Power Action",
    "Sleep",
    "Sleep Computer",
    "Wake Computer",
    "Opens Vetro with the screen of a computer.",
    "Locks a computer and does not open Vetro.",
    "Opens Vetro, then locks a computer or puts it to sleep.",
    "Opens Vetro with the screen of a computer.",
    "Opens the computers of a group in Vetro.",
    "Puts a computer to sleep and does not open Vetro.",
    "Wakes a computer on your network.",
}
widget_intent_keys = {
    "Connect to a Computer",
    "Computer",
    "Lock or Sleep a Computer",
    "Lock",
    "Lock Computer",
    "Power Action",
    "Sleep",
    "Sleep Computer",
    "Opens Vetro with the screen of a computer.",
    "Opens Vetro, then locks a computer or puts it to sleep.",
    "Choose a paired computer, then Lock or Sleep.",
    "Paired Computer",
    "Choose the computer that this widget opens.",
    "Opens Vetro with the screen of a computer.",
    "Computer Status",
    "Choose the computer that this widget shows.",
    "Refresh",
    "Vetro Quick Connect",
    "Choose the computer that this control opens.",
    "Opens Vetro with the screen of a computer.",
}
forbidden_tokens = [
    "VETRO_DISABLE_BILLING",
    "self-build",
    "self-built",
    "self-building",
    "billing disabled",
    "comonadhq",
    "vetro.comonad",
    "comonad.co.uk",
    "homebrew",
    "sparkle",
    "github",
    "http://",
    "https://",
    "www.",
]
forbidden_regexes = [
    (
        "bare web address",
        re.compile(
            r"(?:[^\W_](?:[^\W_-]{0,61}[^\W_])?\.)+[^\W\d_]{2,15}(?:/[^\s。，、；：！？]*)?",
            re.I,
        ),
    ),
    (
        "localized self-build phrase",
        re.compile(
            r"(?:"
            r"auto-?compil\w*|\bcompil\w*|\bkompilier\w*|selbst\s*(?:bauen|gebaut\w*)|"
            r"\b(?:construi\w*|build\w*|bauen)\b.{0,32}\b"
            r"(?:l['’]app\w*|application|vetro|source|sources|quellcode|código|sorgente|gratuit\w*|kostenlos|gratis"
            r"|débloquer|freischalt\w*|desbloquear|sbloccare|vous-?même|selbst|yourself)\b|"
            r"(?:depuis\s+les\s+sources|aus\s+dem\s+quellcode|desde\s+el\s+código\s+fuente"
            r"|dal\s+codice\s+sorgente|do\s+código-?fonte)|"
            r"(?:facturation\s+désactivée|sans\s+facturation|abrechnung\s+deaktiviert|ohne\s+abrechnung"
            r"|facturación\s+desactivada|sin\s+facturación|fatturazione\s+disattivata|senza\s+fatturazione"
            r"|cobrança\s+desativada|sem\s+cobrança)|"
            r"セルフビルド|ソースから(?:ビルド|コンパイル)|課金を?無効|"
            r"셀프\s*빌드|소스에서\s*빌드|직접\s*빌드|(?:결제|과금)\s*비활성화|"
            r"自行(?:编译|构建)|从源码(?:编译|构建)|(?:禁用|停用|关闭)计费"
            r")",
            re.I,
        ),
    ),
]

forbidden_siri_term_re = re.compile(
    r"(?<![A-Za-z])("
    r"macs?|macbooks?|imacs?|macos|osx|iphones?|ipads?|ipados|ios|apple|siri|watch|watchos|tvos|visionos|"
    r"airpods|homepod|carplay|icloud|facetime|imessage|control\s+center"
    r")(?![A-Za-z])",
    re.I,
)
any_placeholder_re = re.compile(r"\$\{([^}]*)\}")
valid_placeholder_name_re = re.compile(r"^[A-Za-z0-9_]+$")


def extract_placeholders(origin: str, text: str) -> Counter:
    counts: Counter = Counter()
    for match in any_placeholder_re.finditer(text):
        token = match.group(1)
        if not valid_placeholder_name_re.fullmatch(token):
            sys.exit(f"ITMS-90626 malformed placeholder '${{{token}}}' in {origin}: {text!r}")
        counts[token] += 1
    stripped = any_placeholder_re.sub("", text)
    if "$" in stripped or "{" in stripped or "}" in stripped:
        sys.exit(f"ITMS-90626 malformed placeholder delimiter in {origin}: {text!r}")
    return counts

info_path = os.path.join(app_dir, "Info.plist")
if not os.path.isfile(info_path):
    sys.exit(f"missing Info.plist in bundle: {info_path}")

with open(info_path, "rb") as f:
    info = plistlib.load(f)

dev_region = info.get("CFBundleDevelopmentRegion")
if dev_region != "en-GB":
    sys.exit(f"unexpected CFBundleDevelopmentRegion: {dev_region!r} (expected 'en-GB')")

bundle_langs = info.get("CFBundleLocalizations")
if bundle_langs != expected_langs:
    sys.exit(f"unexpected CFBundleLocalizations: {bundle_langs!r} (expected {expected_langs!r})")

lproj_dirs = sorted(
    entry[:-6]
    for entry in os.listdir(app_dir)
    if entry.endswith(".lproj") and os.path.isdir(os.path.join(app_dir, entry))
)
if sorted(expected_langs) != lproj_dirs:
    missing = sorted(set(expected_langs) - set(lproj_dirs))
    extra = sorted(set(lproj_dirs) - set(expected_langs))
    sys.exit(f"unexpected .lproj directories: missing={missing} extra={extra} found={lproj_dirs}")


def load_plist_file(path: str):
    with open(path, "rb") as f:
        raw = f.read()
    try:
        return plistlib.loads(raw)
    except Exception:
        xml_bytes = subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", path])
        return plistlib.loads(xml_bytes)


def collect_strings(obj, path_prefix: str):
    results = []
    if isinstance(obj, str):
        results.append((path_prefix, obj))
    elif isinstance(obj, dict):
        for k, v in obj.items():
            if k in ("NSStringFormatSpecTypeKey", "NSStringFormatValueTypeKey"):
                continue
            results.extend(collect_strings(v, f"{path_prefix}.{k}" if path_prefix else str(k)))
    elif isinstance(obj, list):
        for idx, v in enumerate(obj):
            results.extend(collect_strings(v, f"{path_prefix}[{idx}]"))
    return results


def scan_forbidden(origin: str, pairs):
    for key_path, value in pairs:
        low = value.lower()
        for tok in forbidden_tokens:
            if tok.lower() in low:
                sys.exit(
                    f"forbidden self-build word or web URL {tok!r} in {origin} ({key_path}): {value!r}"
                )
        for label, pattern in forbidden_regexes:
            match = pattern.search(value)
            if match:
                sys.exit(
                    f"forbidden {label} {match.group(0)!r} in {origin} ({key_path}): {value!r}"
                )


per_lang_localizable_keys = {}
per_lang_shortcut_keys = {}
scanned_values = 0

for lang in expected_langs:
    lproj = os.path.join(app_dir, f"{lang}.lproj")
    info_strings_path = os.path.join(lproj, "InfoPlist.strings")
    loc_strings_path = os.path.join(lproj, "Localizable.strings")
    loc_dict_path = os.path.join(lproj, "Localizable.stringsdict")
    shortcuts_strings_path = os.path.join(lproj, "AppShortcuts.strings")

    if not os.path.isfile(info_strings_path):
        sys.exit(f"missing {lang}.lproj/InfoPlist.strings")
    if not os.path.isfile(loc_strings_path):
        sys.exit(f"missing {lang}.lproj/Localizable.strings")

    info_strings = load_plist_file(info_strings_path)
    if not isinstance(info_strings, dict):
        sys.exit(f"unexpected InfoPlist.strings format in {lang}.lproj")
    missing_usage = sorted(required_usage_keys - set(info_strings.keys()))
    if missing_usage:
        sys.exit(f"missing usage descriptions in {lang}.lproj/InfoPlist.strings: {missing_usage}")
    for usage_key in sorted(required_usage_keys):
        val = info_strings.get(usage_key, "")
        if not isinstance(val, str) or not val.strip():
            sys.exit(f"empty usage description {usage_key} in {lang}.lproj/InfoPlist.strings")
    info_pairs = collect_strings(info_strings, "InfoPlist")
    scan_forbidden(f"{lang}.lproj/InfoPlist.strings", info_pairs)
    scanned_values += len(info_pairs)

    loc_strings = load_plist_file(loc_strings_path)
    if not isinstance(loc_strings, dict) or not loc_strings:
        sys.exit(f"empty or invalid {lang}.lproj/Localizable.strings")
    loc_pairs = collect_strings(loc_strings, "Localizable")
    for k, v in loc_strings.items():
        if not isinstance(v, str) or not v.strip():
            sys.exit(f"empty localized value for key {k!r} in {lang}.lproj/Localizable.strings")
    for intent_key in sorted(client_intent_keys):
        intent_val = loc_strings.get(intent_key)
        if not isinstance(intent_val, str) or not intent_val.strip():
            sys.exit(f"ITMS-90626 missing intent localization {intent_key!r} in {lang}.lproj/Localizable.strings")
        intent_hit = forbidden_siri_term_re.search(intent_val)
        if intent_hit:
            sys.exit(
                f"ITMS-90626 forbidden Siri Support term {intent_hit.group(1)!r} in {lang}.lproj/Localizable.strings ({intent_key!r}): {intent_val!r}"
            )
    scan_forbidden(f"{lang}.lproj/Localizable.strings", loc_pairs)
    scanned_values += len(loc_pairs)

    lang_keys = set(loc_strings.keys())
    if os.path.isfile(loc_dict_path):
        loc_dict = load_plist_file(loc_dict_path)
        if not isinstance(loc_dict, dict) or not loc_dict:
            sys.exit(f"empty or invalid {lang}.lproj/Localizable.stringsdict")
        dict_pairs = collect_strings(loc_dict, "Localizable.stringsdict")
        for key_path, v in dict_pairs:
            if not v.strip():
                sys.exit(f"empty plural value at {key_path} in {lang}.lproj/Localizable.stringsdict")
        scan_forbidden(f"{lang}.lproj/Localizable.stringsdict", dict_pairs)
        scanned_values += len(dict_pairs)
        lang_keys.update(loc_dict.keys())
    elif lang in non_cjk_langs:
        sys.exit(f"missing {lang}.lproj/Localizable.stringsdict for plural rules")

    per_lang_localizable_keys[lang] = lang_keys

    if not os.path.isfile(shortcuts_strings_path):
        sys.exit(f"missing {lang}.lproj/AppShortcuts.strings")
    shortcuts_strings = load_plist_file(shortcuts_strings_path)
    if not isinstance(shortcuts_strings, dict) or not shortcuts_strings:
        sys.exit(f"empty or invalid {lang}.lproj/AppShortcuts.strings")
    for k, v in shortcuts_strings.items():
        if not isinstance(v, str) or not v.strip():
            sys.exit(f"empty AppShortcuts value for key {k!r} in {lang}.lproj/AppShortcuts.strings")
        key_hit = forbidden_siri_term_re.search(k)
        if key_hit:
            sys.exit(
                f"ITMS-90626 forbidden Siri Support term {key_hit.group(1)!r} in {lang}.lproj/AppShortcuts.strings key: {k!r}"
            )
        val_hit = forbidden_siri_term_re.search(v)
        if val_hit:
            sys.exit(
                f"ITMS-90626 forbidden Siri Support term {val_hit.group(1)!r} in {lang}.lproj/AppShortcuts.strings ({k!r}): {v!r}"
            )
        expected_placeholders = extract_placeholders(f"{lang}.lproj/AppShortcuts.strings key", k)
        if expected_placeholders.get("applicationName", 0) != 1:
            sys.exit(
                f"ITMS-90626 placeholder mismatch in {lang}.lproj/AppShortcuts.strings key {k!r}: must contain exactly one applicationName placeholder"
            )
        actual_placeholders = extract_placeholders(f"{lang}.lproj/AppShortcuts.strings ({k!r})", v)
        if actual_placeholders != expected_placeholders:
            sys.exit(
                f"ITMS-90626 placeholder mismatch in {lang}.lproj/AppShortcuts.strings ({k!r}): "
                f"expected {dict(sorted(expected_placeholders.items()))}, got {dict(sorted(actual_placeholders.items()))} in {v!r}"
            )
    shortcut_pairs = collect_strings(shortcuts_strings, "AppShortcuts")
    scan_forbidden(f"{lang}.lproj/AppShortcuts.strings", shortcut_pairs)
    scanned_values += len(shortcut_pairs)
    per_lang_shortcut_keys[lang] = set(shortcuts_strings.keys())

base_keys = per_lang_localizable_keys["en-GB"]
with open(catalog_path, encoding="utf-8") as f:
    catalog_doc = json.load(f)
expected_catalog_keys = {
    k for k, v in catalog_doc.get("strings", {}).items()
    if v.get("shouldTranslate", True) is not False
}
missing_from_bundle = sorted(expected_catalog_keys - base_keys)
if missing_from_bundle:
    sys.exit(
        f"en-GB.lproj missing {len(missing_from_bundle)} keys from Localizable.xcstrings: {missing_from_bundle[:5]}"
    )

for lang in expected_langs:
    missing_keys = sorted(base_keys - per_lang_localizable_keys[lang])
    if missing_keys:
        sys.exit(
            f"{lang}.lproj missing {len(missing_keys)} Localizable keys compared to en-GB: {missing_keys[:5]}"
        )

with open(shortcuts_catalog_path, encoding="utf-8") as f:
    shortcuts_catalog_doc = json.load(f)
expected_shortcut_keys = {
    k for k, v in shortcuts_catalog_doc.get("strings", {}).items()
    if v.get("shouldTranslate", True) is not False
}
required_shortcut_phrases = {
    "Connect to ${host} in ${applicationName}",
    "Open ${host} with ${applicationName}",
    "Connect to ${group} in ${applicationName}",
    "Open ${group} with ${applicationName}",
    "Lock ${host} in ${applicationName}",
    "Sleep ${host} in ${applicationName}",
    "Wake ${host} in ${applicationName}",
}
missing_declared_phrases = sorted(required_shortcut_phrases - expected_shortcut_keys)
if missing_declared_phrases:
    sys.exit(f"AppShortcuts.xcstrings missing required spoken phrases: {missing_declared_phrases}")
for lang in expected_langs:
    missing_shortcut_keys = sorted(expected_shortcut_keys - per_lang_shortcut_keys[lang])
    if missing_shortcut_keys:
        sys.exit(
            f"{lang}.lproj/AppShortcuts.strings missing {len(missing_shortcut_keys)} spoken phrases: {missing_shortcut_keys}"
        )

for entry in sorted(os.listdir(app_dir)):
    if entry.endswith(".loctable"):
        loctable_path = os.path.join(app_dir, entry)
        loctable = load_plist_file(loctable_path)
        pairs = collect_strings(loctable, entry)
        scan_forbidden(entry, pairs)
        scanned_values += len(pairs)

binary_path = os.path.join(app_dir, "VetroClient")
if not os.path.isfile(binary_path):
    sys.exit(f"missing StoreKit executable in bundle: {binary_path}")
with open(binary_path, "rb") as f:
    binary_lower = f.read().lower()
binary_forbidden = [
    "Self-built binary with billing disabled",
    "Self-built client ready",
    "VETRO_DISABLE_BILLING",
    "docs/self-building",
]
for marker in binary_forbidden:
    if marker.lower().encode("utf-8") in binary_lower:
        sys.exit(f"forbidden self-build string {marker!r} in StoreKit executable: {binary_path}")

widget_dir = os.path.join(app_dir, "PlugIns", "VetroWidgets.appex")
if not os.path.isdir(widget_dir):
    sys.exit(f"missing embedded widget extension bundle: {widget_dir}")

widget_info_path = os.path.join(widget_dir, "Info.plist")
if not os.path.isfile(widget_info_path):
    sys.exit(f"missing Info.plist in widget extension: {widget_info_path}")
with open(widget_info_path, "rb") as f:
    widget_info = plistlib.load(f)
if widget_info.get("CFBundleDevelopmentRegion") != "en-GB":
    sys.exit(f"unexpected widget CFBundleDevelopmentRegion: {widget_info.get('CFBundleDevelopmentRegion')!r}")
if widget_info.get("CFBundleLocalizations") != expected_langs:
    sys.exit(f"unexpected widget CFBundleLocalizations: {widget_info.get('CFBundleLocalizations')!r}")

widget_lproj_dirs = sorted(
    entry[:-6]
    for entry in os.listdir(widget_dir)
    if entry.endswith(".lproj") and os.path.isdir(os.path.join(widget_dir, entry))
)
if sorted(expected_langs) != widget_lproj_dirs:
    missing = sorted(set(expected_langs) - set(widget_lproj_dirs))
    extra = sorted(set(widget_lproj_dirs) - set(expected_langs))
    sys.exit(
        f"unexpected widget .lproj directories: missing={missing} extra={extra} found={widget_lproj_dirs}"
    )

widget_per_lang_keys = {}
for lang in expected_langs:
    lproj = os.path.join(widget_dir, f"{lang}.lproj")
    loc_strings_path = os.path.join(lproj, "Localizable.strings")
    if not os.path.isfile(loc_strings_path):
        sys.exit(f"missing widget {lang}.lproj/Localizable.strings")
    loc_strings = load_plist_file(loc_strings_path)
    if not isinstance(loc_strings, dict) or not loc_strings:
        sys.exit(f"empty or invalid widget {lang}.lproj/Localizable.strings")
    for k, v in loc_strings.items():
        if not isinstance(v, str) or not v.strip():
            sys.exit(f"empty widget localized value for key {k!r} in {lang}.lproj/Localizable.strings")
    for intent_key in sorted(widget_intent_keys):
        intent_val = loc_strings.get(intent_key)
        if not isinstance(intent_val, str) or not intent_val.strip():
            sys.exit(
                f"ITMS-90626 missing widget intent localization {intent_key!r} in VetroWidgets.appex/{lang}.lproj/Localizable.strings"
            )
        intent_hit = forbidden_siri_term_re.search(intent_val)
        if intent_hit:
            sys.exit(
                f"ITMS-90626 forbidden Siri Support term {intent_hit.group(1)!r} in VetroWidgets.appex/{lang}.lproj/Localizable.strings ({intent_key!r}): {intent_val!r}"
            )
    loc_pairs = collect_strings(loc_strings, "WidgetLocalizable")
    scan_forbidden(f"VetroWidgets.appex/{lang}.lproj/Localizable.strings", loc_pairs)
    scanned_values += len(loc_pairs)
    widget_per_lang_keys[lang] = set(loc_strings.keys())

with open(widget_catalog_path, encoding="utf-8") as f:
    widget_catalog_doc = json.load(f)
expected_widget_keys = {
    k for k, v in widget_catalog_doc.get("strings", {}).items()
    if v.get("shouldTranslate", True) is not False
}
widget_base_keys = widget_per_lang_keys["en-GB"]
missing_widget_base = sorted(expected_widget_keys - widget_base_keys)
if missing_widget_base:
    sys.exit(
        f"widget en-GB.lproj missing {len(missing_widget_base)} keys from Widgets/Localizable.xcstrings: {missing_widget_base[:5]}"
    )
for lang in expected_langs:
    missing_lang_keys = sorted(widget_base_keys - widget_per_lang_keys[lang])
    if missing_lang_keys:
        sys.exit(
            f"widget {lang}.lproj missing {len(missing_lang_keys)} Localizable keys compared to en-GB: {missing_lang_keys[:5]}"
        )

for entry in sorted(os.listdir(widget_dir)):
    if entry.endswith(".loctable"):
        loctable_path = os.path.join(widget_dir, entry)
        loctable = load_plist_file(loctable_path)
        pairs = collect_strings(loctable, f"VetroWidgets/{entry}")
        scan_forbidden(f"VetroWidgets.appex/{entry}", pairs)
        scanned_values += len(pairs)

widget_binary_path = os.path.join(widget_dir, "VetroWidgets")
if not os.path.isfile(widget_binary_path):
    sys.exit(f"missing VetroWidgets executable in bundle: {widget_binary_path}")
with open(widget_binary_path, "rb") as f:
    widget_binary_lower = f.read().lower()
for marker in binary_forbidden:
    if marker.lower().encode("utf-8") in widget_binary_lower:
        sys.exit(f"forbidden self-build string {marker!r} in VetroWidgets executable: {widget_binary_path}")

print(
    f"AUDIT_OK lproj={len(lproj_dirs)} keys_per_language={len(base_keys)} "
    f"shortcut_phrases_per_language={len(expected_shortcut_keys)} "
    f"widget_lproj={len(widget_lproj_dirs)} widget_keys_per_language={len(widget_base_keys)} "
    f"usage_keys={len(required_usage_keys)} scanned_values={scanned_values}"
)
PY
}

verify_negative_controls() {
  local source_app=$1

  # Negative control 1: missing .lproj directory must fail
  local missing_lproj_app="$TMP_ROOT/neg_missing_lproj.app"
  rm -rf "$missing_lproj_app"
  cp -R "$source_app" "$missing_lproj_app"
  rm -rf "$missing_lproj_app/it.lproj"
  local missing_err=""
  if missing_err=$(audit_app_bundle "$missing_lproj_app" 2>&1); then
    echo "Expected missing it.lproj negative control to fail" >&2
    exit 1
  fi
  if [[ "$missing_err" != *"unexpected .lproj directories"* ]] || [[ "$missing_err" != *"it"* ]]; then
    echo "Expected missing it.lproj error, got: $missing_err" >&2
    exit 1
  fi

  # Negative control 2: planted self-build token must fail
  local self_build_app="$TMP_ROOT/neg_self_build.app"
  rm -rf "$self_build_app"
  cp -R "$source_app" "$self_build_app"
  python3 - "$self_build_app/fr.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Disconnect"] = "Build with VETRO_DISABLE_BILLING"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local self_build_err=""
  if self_build_err=$(audit_app_bundle "$self_build_app" 2>&1); then
    echo "Expected planted self-build token negative control to fail" >&2
    exit 1
  fi
  if [[ "$self_build_err" != *"forbidden self-build word or web URL"* ]] || [[ "$self_build_err" != *"VETRO_DISABLE_BILLING"* ]]; then
    echo "Expected VETRO_DISABLE_BILLING error, got: $self_build_err" >&2
    exit 1
  fi

  # Negative control 3: planted web URL must fail
  local web_url_app="$TMP_ROOT/neg_web_url.app"
  rm -rf "$web_url_app"
  cp -R "$source_app" "$web_url_app"
  python3 - "$web_url_app/de.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Disconnect"] = "Siehe https://example.com"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local web_url_err=""
  if web_url_err=$(audit_app_bundle "$web_url_app" 2>&1); then
    echo "Expected planted web URL negative control to fail" >&2
    exit 1
  fi
  if [[ "$web_url_err" != *"forbidden self-build word or web URL"* ]] || [[ "$web_url_err" != *"https://"* ]]; then
    echo "Expected web URL error, got: $web_url_err" >&2
    exit 1
  fi

  # Negative control 4: planted self-build string in StoreKit executable must fail
  local exec_self_build_app="$TMP_ROOT/neg_exec_self_build.app"
  rm -rf "$exec_self_build_app"
  cp -R "$source_app" "$exec_self_build_app"
  printf '\nSelf-built binary with billing disabled.\n' >> "$exec_self_build_app/VetroClient"
  local exec_err=""
  if exec_err=$(audit_app_bundle "$exec_self_build_app" 2>&1); then
    echo "Expected StoreKit executable self-build string negative control to fail" >&2
    exit 1
  fi
  if [[ "$exec_err" != *"forbidden self-build string"* ]] || [[ "$exec_err" != *"Self-built binary with billing disabled"* ]]; then
    echo "Expected executable self-build string error, got: $exec_err" >&2
    exit 1
  fi

  # Negative control 5: planted bare web addresses (non-ASCII label + Cyrillic TLD) must fail
  local bare_url_app="$TMP_ROOT/neg_bare_url.app"
  rm -rf "$bare_url_app"
  cp -R "$source_app" "$bare_url_app"
  python3 - "$bare_url_app/zh-Hans.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Disconnect"] = "请访问 示例.中国/guide。"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local bare_url_err=""
  if bare_url_err=$(audit_app_bundle "$bare_url_app" 2>&1); then
    echo "Expected planted non-ASCII IDN web address negative control to fail" >&2
    exit 1
  fi
  if [[ "$bare_url_err" != *"forbidden bare web address"* ]] || [[ "$bare_url_err" != *"示例.中国/guide"* ]]; then
    echo "Expected bare IDN web address error, got: $bare_url_err" >&2
    exit 1
  fi

  python3 - "$bare_url_app/zh-Hans.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Disconnect"] = "vetro.рф/guide"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  if bare_url_err=$(audit_app_bundle "$bare_url_app" 2>&1); then
    echo "Expected planted Cyrillic TLD web address negative control to fail" >&2
    exit 1
  fi
  if [[ "$bare_url_err" != *"forbidden bare web address"* ]] || [[ "$bare_url_err" != *"vetro.рф/guide"* ]]; then
    echo "Expected Cyrillic TLD web address error, got: $bare_url_err" >&2
    exit 1
  fi

  # Negative control 6: planted localized French self-build instruction must fail
  local fr_self_build_app="$TMP_ROOT/neg_fr_self_build.app"
  rm -rf "$fr_self_build_app"
  cp -R "$source_app" "$fr_self_build_app"
  python3 - "$fr_self_build_app/fr.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Disconnect"] = "Vous pouvez vous-même compiler l’application."
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local fr_self_build_err=""
  if fr_self_build_err=$(audit_app_bundle "$fr_self_build_app" 2>&1); then
    echo "Expected planted French self-build phrase negative control to fail" >&2
    exit 1
  fi
  if [[ "$fr_self_build_err" != *"forbidden localized self-build phrase"* ]]; then
    echo "Expected localized self-build phrase error, got: $fr_self_build_err" >&2
    exit 1
  fi

  # Negative control 7: missing ja.lproj in PlugIns/VetroWidgets.appex must fail
  local missing_widget_lproj_app="$TMP_ROOT/neg_missing_widget_lproj.app"
  rm -rf "$missing_widget_lproj_app"
  cp -R "$source_app" "$missing_widget_lproj_app"
  rm -rf "$missing_widget_lproj_app/PlugIns/VetroWidgets.appex/ja.lproj"
  local widget_lproj_err=""
  if widget_lproj_err=$(audit_app_bundle "$missing_widget_lproj_app" 2>&1); then
    echo "Expected missing widget ja.lproj negative control to fail" >&2
    exit 1
  fi
  if [[ "$widget_lproj_err" != *"unexpected widget .lproj directories"* ]] || [[ "$widget_lproj_err" != *"ja"* ]]; then
    echo "Expected missing widget ja.lproj error, got: $widget_lproj_err" >&2
    exit 1
  fi

  # Negative control 8: planted self-build token in widget Localizable.strings must fail
  local widget_token_app="$TMP_ROOT/neg_widget_token.app"
  rm -rf "$widget_token_app"
  cp -R "$source_app" "$widget_token_app"
  python3 - "$widget_token_app/PlugIns/VetroWidgets.appex/fr.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
first_key = next(iter(doc.keys()))
doc[first_key] = "Build with VETRO_DISABLE_BILLING"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local widget_token_err=""
  if widget_token_err=$(audit_app_bundle "$widget_token_app" 2>&1); then
    echo "Expected widget self-build token negative control to fail" >&2
    exit 1
  fi
  if [[ "$widget_token_err" != *"forbidden self-build word or web URL"* ]] || [[ "$widget_token_err" != *"VETRO_DISABLE_BILLING"* ]]; then
    echo "Expected widget VETRO_DISABLE_BILLING error, got: $widget_token_err" >&2
    exit 1
  fi

  # Negative control 9: planted self-build string in VetroWidgets executable must fail
  local widget_exec_app="$TMP_ROOT/neg_widget_exec.app"
  rm -rf "$widget_exec_app"
  cp -R "$source_app" "$widget_exec_app"
  printf '\nSelf-built binary with billing disabled.\n' >> "$widget_exec_app/PlugIns/VetroWidgets.appex/VetroWidgets"
  local widget_exec_err=""
  if widget_exec_err=$(audit_app_bundle "$widget_exec_app" 2>&1); then
    echo "Expected VetroWidgets executable self-build string negative control to fail" >&2
    exit 1
  fi
  if [[ "$widget_exec_err" != *"forbidden self-build string"* ]] || [[ "$widget_exec_err" != *"VetroWidgets"* ]]; then
    echo "Expected VetroWidgets executable self-build error, got: $widget_exec_err" >&2
    exit 1
  fi

  # Negative control 10: missing spoken phrase in de.lproj/AppShortcuts.strings must fail
  local missing_shortcut_app="$TMP_ROOT/neg_missing_shortcut.app"
  rm -rf "$missing_shortcut_app"
  cp -R "$source_app" "$missing_shortcut_app"
  python3 - "$missing_shortcut_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc.pop("Connect to ${host} in ${applicationName}", None)
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local shortcut_err=""
  if shortcut_err=$(audit_app_bundle "$missing_shortcut_app" 2>&1); then
    echo "Expected missing AppShortcuts spoken phrase negative control to fail" >&2
    exit 1
  fi
  if [[ "$shortcut_err" != *"AppShortcuts.strings missing"* ]]; then
    echo "Expected missing AppShortcuts spoken phrase error, got: $shortcut_err" >&2
    exit 1
  fi

  local siri_term_app="$TMP_ROOT/neg_siri_term.app"
  rm -rf "$siri_term_app"
  cp -R "$source_app" "$siri_term_app"
  python3 - "$siri_term_app/ja.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Connect to ${host} in ${applicationName}"] = "${applicationName}で${mac}に接続"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local siri_term_err=""
  if siri_term_err=$(audit_app_bundle "$siri_term_app" 2>&1); then
    echo "Expected forbidden Siri Support term in AppShortcuts.strings to fail" >&2
    exit 1
  fi
  if [[ "$siri_term_err" != *"ITMS-90626 forbidden Siri Support term 'mac'"* ]]; then
    echo "Expected ITMS-90626 forbidden Siri Support term error, got: $siri_term_err" >&2
    exit 1
  fi

  local missing_ph_app="$TMP_ROOT/neg_missing_placeholder.app"
  rm -rf "$missing_ph_app"
  cp -R "$source_app" "$missing_ph_app"
  python3 - "$missing_ph_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Connect to ${host} in ${applicationName}"] = "Mit Host in ${applicationName} verbinden"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local missing_ph_err=""
  if missing_ph_err=$(audit_app_bundle "$missing_ph_app" 2>&1); then
    echo "Expected missing placeholder in AppShortcuts.strings to fail" >&2
    exit 1
  fi
  if [[ "$missing_ph_err" != *"ITMS-90626 placeholder mismatch"* ]]; then
    echo "Expected ITMS-90626 placeholder mismatch error, got: $missing_ph_err" >&2
    exit 1
  fi

  local imac_sc_app="$TMP_ROOT/neg_imac_shortcut.app"
  rm -rf "$imac_sc_app"
  cp -R "$source_app" "$imac_sc_app"
  python3 - "$imac_sc_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Open ${host} with ${applicationName}"] = "iMac ${host} mit ${applicationName} öffnen"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local imac_sc_err=""
  if imac_sc_err=$(audit_app_bundle "$imac_sc_app" 2>&1); then
    echo "Expected iMac in AppShortcuts.strings to fail" >&2
    exit 1
  fi
  if [[ "$imac_sc_err" != *"ITMS-90626 forbidden Siri Support term 'iMac'"* ]]; then
    echo "Expected ITMS-90626 iMac error, got: $imac_sc_err" >&2
    exit 1
  fi

  local malformed_ph_app="$TMP_ROOT/neg_malformed_placeholder.app"
  rm -rf "$malformed_ph_app"
  cp -R "$source_app" "$malformed_ph_app"
  python3 - "$malformed_ph_app/de.lproj/AppShortcuts.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Open ${host} with ${applicationName}"] = "Open ${host} ${host-name} with ${applicationName}"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local malformed_ph_err=""
  if malformed_ph_err=$(audit_app_bundle "$malformed_ph_app" 2>&1); then
    echo "Expected malformed placeholder in AppShortcuts.strings to fail" >&2
    exit 1
  fi
  if [[ "$malformed_ph_err" != *"ITMS-90626 malformed placeholder"* ]]; then
    echo "Expected ITMS-90626 malformed placeholder error, got: $malformed_ph_err" >&2
    exit 1
  fi

  local widget_siri_app="$TMP_ROOT/neg_widget_siri_term.app"
  rm -rf "$widget_siri_app"
  cp -R "$source_app" "$widget_siri_app"
  python3 - "$widget_siri_app/PlugIns/VetroWidgets.appex/ja.lproj/Localizable.strings" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    doc = plistlib.load(f)
doc["Opens Vetro with the screen of a computer."] = "ペアリング済みのMacBookに接続します。"
with open(p, "wb") as f:
    plistlib.dump(doc, f, fmt=plistlib.FMT_BINARY)
PY
  local widget_siri_err=""
  if widget_siri_err=$(audit_app_bundle "$widget_siri_app" 2>&1); then
    echo "Expected MacBook in widget intent localization to fail" >&2
    exit 1
  fi
  if [[ "$widget_siri_err" != *"ITMS-90626 forbidden Siri Support term 'MacBook'"* ]]; then
    echo "Expected ITMS-90626 MacBook widget localization error, got: $widget_siri_err" >&2
    exit 1
  fi
}

checkLocalizations() {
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
  verify_negative_controls "$archived_app"
  audit_app_bundle "$archived_app"
  echo "VetroClient and VetroWidgets Release localizations verified: 9 .lproj directories each, 7 spoken App Shortcuts phrases per language, 4 usage descriptions per language, 0 ITMS-90626 Siri Support terms, 0 self-build words or web URLs, and 15 negative controls passed."
}

if [[ "${1:-}" == "--audit-app" ]]; then
  verify_negative_controls "$2"
  audit_app_bundle "$2"
else
  checkLocalizations
fi
