#!/bin/sh
# [control:host-dmg-packaging] [control:host-appcast-channels] [control:host-appcast-branch-publish] [control:host-homebrew-cask] [control:host-release-workflow] [control:host-packaging-app-names] [control:host-dmg-notices] [control:host-release-version-27]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

for script in \
  "$REPO_ROOT/scripts/parse-release-version.sh" \
  "$REPO_ROOT/scripts/package-host-dmg.sh" \
  "$REPO_ROOT/scripts/package-host-notices.py" \
  "$REPO_ROOT/scripts/dmg/make-image.sh" \
  "$REPO_ROOT/scripts/dmg/verify-layout.sh" \
  "$REPO_ROOT/scripts/generate-host-appcast.sh" \
  "$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  "$REPO_ROOT/scripts/generate-homebrew-cask.sh"; do
  test -x "$script"
done

[ -n "${VETRO_HAS_PROJECT:-}" ] || xcodegen generate --project apps

RELEASE_SETTINGS=$(
  xcodebuild -project apps/Vetro.xcodeproj \
    -scheme VetroHost \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -showBuildSettings 2>/dev/null
)

SELFHOSTED_SETTINGS=$(
  xcodebuild -project apps/Vetro.xcodeproj \
    -scheme VetroHostSelfHosted \
    -configuration SelfHostedRelease \
    -destination 'generic/platform=macOS' \
    -showBuildSettings 2>/dev/null
)

assert_setting_in() {
  settings="$1"
  key="$2"
  expected="$3"
  actual=$(printf '%s\n' "$settings" | awk -F ' = ' -v k="$key" '$1 ~ ("^[[:space:]]*" k "$") {print $2; exit}')
  if [ "$actual" != "$expected" ]; then
    echo "VetroHost build setting $key mismatch: expected '$expected', got '$actual'" >&2
    exit 1
  fi
}

assert_setting_in "$RELEASE_SETTINGS" "PRODUCT_BUNDLE_IDENTIFIER" "uk.co.comonad.vetro.host"
assert_setting_in "$RELEASE_SETTINGS" "DEVELOPMENT_TEAM" "2NXKTJVY86"
assert_setting_in "$RELEASE_SETTINGS" "CODE_SIGN_STYLE" "Manual"
assert_setting_in "$RELEASE_SETTINGS" "CODE_SIGN_IDENTITY" "Developer ID Application"
assert_setting_in "$RELEASE_SETTINGS" "ENABLE_HARDENED_RUNTIME" "YES"
assert_setting_in "$RELEASE_SETTINGS" "OTHER_CODE_SIGN_FLAGS" "--timestamp"
assert_setting_in "$RELEASE_SETTINGS" "ASSETCATALOG_COMPILER_APPICON_NAME" "AppIcon"
assert_setting_in "$RELEASE_SETTINGS" "VETRO_SPARKLE_FEED_URL" "https://vetro.comonad.co.uk/appcast.xml"
assert_setting_in "$RELEASE_SETTINGS" "MACOSX_DEPLOYMENT_TARGET" "27.0"
assert_setting_in "$RELEASE_SETTINGS" "ARCHS" "arm64"

assert_setting_in "$SELFHOSTED_SETTINGS" "VETRO_SPARKLE_FEED_URL" ""
assert_setting_in "$SELFHOSTED_SETTINGS" "VETRO_SPARKLE_PUBLIC_ED_KEY" ""

for bad_tag in "1.0.0" "v1.0" "v0.1.0-foo.1" "v0.1.0-beta.0" "v100.0.0" "v01.0.0" "v0.1.0-beta.100"; do
  if "$REPO_ROOT/scripts/parse-release-version.sh" "$bad_tag" >/dev/null 2>&1; then
    echo "Expected invalid tag '$bad_tag' to fail" >&2
    exit 1
  fi
done

parse_build() {
  "$REPO_ROOT/scripts/parse-release-version.sh" "$1" | awk -F= '$1=="BUILD_NUMBER"{print $2}'
}

B_010=$(parse_build "v0.1.0")
B_A1=$(parse_build "v0.2.0-alpha.1")
B_B2=$(parse_build "v0.2.0-beta.2")
B_B10=$(parse_build "v0.2.0-beta.10")
B_RC1=$(parse_build "v0.2.0-rc.1")
B_020=$(parse_build "v0.2.0")
B_100=$(parse_build "v1.0.0")

test "$B_010" -gt 1
test "$B_010" -lt "$B_A1"
test "$B_A1" -lt "$B_B2"
test "$B_B2" -lt "$B_B10"
test "$B_B10" -lt "$B_RC1"
test "$B_RC1" -lt "$B_020"
test "$B_020" -lt "$B_100"

if "$REPO_ROOT/scripts/package-host-dmg.sh" --unsigned --notary-profile fake >/dev/null 2>&1; then
  echo "Expected unsigned notarization request to fail" >&2
  exit 1
fi

if "$REPO_ROOT/scripts/package-host-dmg.sh" --unsigned --version 0.2.0-beta.1 >/dev/null 2>&1; then
  echo "Expected --version without --build-number to fail" >&2
  exit 1
fi

grep -q "XPCServices/Installer.xpc" "$REPO_ROOT/scripts/package-host-dmg.sh"
grep -q "XPCServices/Downloader.xpc" "$REPO_ROOT/scripts/package-host-dmg.sh"
grep -q "verify_hardened_signature" "$REPO_ROOT/scripts/package-host-dmg.sh"
if grep -E 'stapler staple' "$REPO_ROOT/scripts/package-host-dmg.sh" | grep -Eq 'ZIP_PATH|\.zip'; then
  echo "package-host-dmg.sh must not run stapler staple on .zip archives" >&2
  exit 1
fi

TMP_OUT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-dmg-verify.XXXXXX")
MOUNT_POINT=$(mktemp -d "${TMPDIR:-/tmp}/vetro-dmg-mount.XXXXXX")
UNZIP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-zip-verify.XXXXXX")
DERIVED_DATA=$(mktemp -d "${TMPDIR:-/tmp}/vetro-dd-verify.XXXXXX")
cleanup() {
  hdiutil detach "$MOUNT_POINT" -quiet >/dev/null 2>&1 || true
  rm -rf "$TMP_OUT" "$MOUNT_POINT" "$UNZIP_DIR" "$DERIVED_DATA"
}
trap cleanup EXIT

mkdir -p "$TMP_OUT/Vetro for Mac.app"
printf 'stale' > "$TMP_OUT/Vetro for Mac.app/stale.txt"
printf 'stale-dmg' > "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg"

"$REPO_ROOT/scripts/package-host-dmg.sh" \
  --unsigned \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --output-dir "$TMP_OUT" \
  --derived-data "$DERIVED_DATA"

test ! -e "$TMP_OUT/Vetro for Mac.app/stale.txt"
test -z "$(find "$TMP_OUT" -maxdepth 1 -name '.vetro-publish.*')"

test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg"
test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg.sha256"
test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.zip"
test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.zip.sha256"
(cd "$TMP_OUT" && shasum -a 256 -c VetroHost-0.2.0-beta.1.dmg.sha256)
(cd "$TMP_OUT" && shasum -a 256 -c VetroHost-0.2.0-beta.1.zip.sha256)

hdiutil attach "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg" -mountpoint "$MOUNT_POINT" -nobrowse -readonly -quiet
test -d "$MOUNT_POINT/Vetro for Mac.app"
test -L "$MOUNT_POINT/Applications"
"$REPO_ROOT/scripts/dmg/verify-layout.sh" "$MOUNT_POINT"
test -f "$MOUNT_POINT/THIRD-PARTY-NOTICES.txt"
test -f "$MOUNT_POINT/Vetro for Mac.app/Contents/Resources/Assets.car"
test -f "$MOUNT_POINT/Vetro for Mac.app/Contents/Resources/AppIcon.icns"
test -f "$MOUNT_POINT/Vetro for Mac.app/Contents/Resources/ThirdPartyNotices.json"
test -f "$MOUNT_POINT/Vetro for Mac.app/Contents/Resources/THIRD-PARTY-NOTICES.txt"
cmp -s "$REPO_ROOT/apps/HostMac/Resources/ThirdPartyNotices.json" \
  "$MOUNT_POINT/Vetro for Mac.app/Contents/Resources/ThirdPartyNotices.json"
cmp -s "$MOUNT_POINT/THIRD-PARTY-NOTICES.txt" \
  "$MOUNT_POINT/Vetro for Mac.app/Contents/Resources/THIRD-PARTY-NOTICES.txt"
for required_notice in \
  "Vetro for Mac" \
  "Go Standard Library & Runtime" \
  "Sparkle (2.10.1)" \
  "llama.cpp (b13368)" \
  "whisper.cpp (b5907)" \
  "cloudflared (2026.11.2)" \
  "github.com/coder/websocket" \
  "github.com/mitchellh/go-ps" \
  "github.com/tailscale/certstore" \
  "github.com/tailscale/hujson"; do
  grep -Fq "$required_notice" "$MOUNT_POINT/THIRD-PARTY-NOTICES.txt"
done
test -x "$MOUNT_POINT/Vetro for Mac.app/Contents/Frameworks/llama.framework/llama"
test -x "$MOUNT_POINT/Vetro for Mac.app/Contents/Frameworks/whisper.framework/whisper"
test -z "$(find "$MOUNT_POINT/Vetro for Mac.app" \( -name '*.gguf' -o -name 'ggml-*.bin' \) -print -quit)"
test -d "$MOUNT_POINT/Vetro for Mac.app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc"
test -d "$MOUNT_POINT/Vetro for Mac.app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc"
test -f "$MOUNT_POINT/Vetro for Mac.app/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate"
test -d "$MOUNT_POINT/Vetro for Mac.app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app"

DMG_VOLNAME=$(diskutil info -plist "$MOUNT_POINT" | plutil -extract VolumeName raw -)
test "$DMG_VOLNAME" = "Vetro for Mac"
DMG_DISPLAY_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleDisplayName" "$MOUNT_POINT/Vetro for Mac.app/Contents/Info.plist")
test "$DMG_DISPLAY_NAME" = "Vetro for Mac"
DMG_SHORT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MOUNT_POINT/Vetro for Mac.app/Contents/Info.plist")
DMG_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$MOUNT_POINT/Vetro for Mac.app/Contents/Info.plist")
test "$DMG_SHORT" = "0.2.0-beta.1"
test "$DMG_BUILD" = "200201"
DMG_MINIMUM=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$MOUNT_POINT/Vetro for Mac.app/Contents/Info.plist")
test "$DMG_MINIMUM" = "27.0"
test "$(lipo -archs "$MOUNT_POINT/Vetro for Mac.app/Contents/MacOS/VetroHost")" = "arm64"
KEEPER="$MOUNT_POINT/Vetro for Mac.app/Contents/Library/LoginItems/VetroKeeper.app"
test "$(lipo -archs "$KEEPER/Contents/MacOS/VetroKeeper")" = "arm64"
test "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$KEEPER/Contents/Info.plist")" = "uk.co.comonad.vetro.host.keeper"
ASK="$MOUNT_POINT/Vetro for Mac.app/Contents/Helpers/VetroAsk"
test "$(lipo -archs "$ASK")" = "arm64"
test -z "$(printf '{}' | "$ASK")"

ditto -x -k "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" "$UNZIP_DIR"
test -d "$UNZIP_DIR/Vetro for Mac.app/Contents/Frameworks/Sparkle.framework"
test -f "$UNZIP_DIR/Vetro for Mac.app/Contents/Resources/ThirdPartyNotices.json"
test -f "$UNZIP_DIR/Vetro for Mac.app/Contents/Resources/THIRD-PARTY-NOTICES.txt"
cmp -s "$MOUNT_POINT/THIRD-PARTY-NOTICES.txt" \
  "$UNZIP_DIR/Vetro for Mac.app/Contents/Resources/THIRD-PARTY-NOTICES.txt"

/usr/bin/python3 "$REPO_ROOT/scripts/package-host-notices.py" \
  --app "$UNZIP_DIR/Vetro for Mac.app" \
  --repo-root "$REPO_ROOT" \
  --derived-data "$DERIVED_DATA"

/usr/bin/python3 - "$REPO_ROOT" "$UNZIP_DIR/Vetro for Mac.app" "$DERIVED_DATA" "$TMP_OUT" <<'PY'
import json
import os
import shutil
import subprocess
import sys

repo_root, source_app, derived_data, tmp_out = sys.argv[1:5]
script = os.path.join(repo_root, "scripts", "package-host-notices.py")

def run_case(name, mutate, derived_override=None, extra_args=None):
    app_copy = os.path.join(tmp_out, f"neg-{name}.app")
    if os.path.exists(app_copy):
        shutil.rmtree(app_copy)
    shutil.copytree(source_app, app_copy, symlinks=True)
    notices_path = os.path.join(app_copy, "Contents", "Resources", "ThirdPartyNotices.json")
    notices_txt = os.path.join(app_copy, "Contents", "Resources", "THIRD-PARTY-NOTICES.txt")
    if os.path.exists(notices_txt):
        os.remove(notices_txt)
    if mutate is not None:
        mutate(notices_path)
    cmd = ["/usr/bin/python3", script, "--app", app_copy, "--repo-root", repo_root]
    dd = derived_data if derived_override is None else derived_override
    if dd is not False:
        cmd.extend(["--derived-data", dd])
    if extra_args:
        cmd.extend(extra_args)
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode == 0:
        sys.exit(f"Expected negative notice check {name!r} to fail")
    if os.path.exists(notices_txt):
        sys.exit(f"Expected negative notice check {name!r} not to write THIRD-PARTY-NOTICES.txt")
    return proc.stderr

def mutate_json(path, fn):
    with open(path, encoding="utf-8") as f:
        doc = json.load(f)
    fn(doc)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(doc, f)

err = run_case("missing-json", lambda p: os.remove(p))
assert "Expected ThirdPartyNotices.json" in err, err

def drop_certstore_dup_hujson(doc):
    entries = []
    for entry in doc["entries"]:
        if entry["id"] == "github.com/tailscale/certstore":
            continue
        entries.append(entry)
        if entry["id"] == "github.com/tailscale/hujson":
            entries.append(dict(entry))
    doc["entries"] = entries

err = run_case("certstore-missing-hujson-dup", lambda p: mutate_json(p, drop_certstore_dup_hujson))
assert "certstore" in err and "duplicate" in err, err

def move_certstore_unlinked(doc):
    doc["entries"] = [e for e in doc["entries"] if e["id"] != "github.com/tailscale/certstore"]
    doc["unlinkedGoModules"].append("github.com/tailscale/certstore")

err = run_case("certstore-unlinked", lambda p: mutate_json(p, move_certstore_unlinked))
assert "certstore" in err, err

def wrong_runtime(doc):
    next(item for item in doc["entries"] if item["id"] == "llama")["version"] = "other"

err = run_case("mismatched-runtime", lambda p: mutate_json(p, wrong_runtime))
assert "llama notice" in err, err

def sparkle_markers_only(doc):
    for entry in doc["entries"]:
        if entry["id"] == "sparkle":
            entry["licenseText"] = "\n".join([
                "Copyright (c) 2006-2013 Andy Matuschak.",
                "EXTERNAL LICENSES",
                "bsdiff 4.3",
                "Copyright 2003-2005 Colin Percival",
                "Copyright (c) 2008-2010 Yuta Mori",
                "Copyright (c) 2015 Orson Peters",
                "SUSignatureVerifier.m",
                "Copyright (c) 2011 Mark Hamlin.",
            ])

err = run_case("sparkle-markers-only", lambda p: mutate_json(p, sparkle_markers_only))
assert "sparkle" in err, err

empty_dd = os.path.join(tmp_out, "empty-derived-data")
os.makedirs(empty_dd, exist_ok=True)
err = run_case("missing-sparkle-reference", None, derived_override=empty_dd)
assert "Sparkle LICENSE reference missing" in err, err

err = run_case("omitted-derived-data-flag", None, derived_override=False)
assert "--derived-data" in err, err

def cloudflared_strip_redistribution_terms(doc):
    for entry in doc["entries"]:
        if entry["id"] == "cloudflared":
            text = entry["licenseText"]
            start = text.index("4. Redistribution.")
            end = text.index("5. Submission of Contributions.")
            entry["licenseText"] = text[:start] + "4. Redistribution.\n\n   " + text[end:]

err = run_case("cloudflared-strip-redistribution", lambda p: mutate_json(p, cloudflared_strip_redistribution_terms))
assert "cloudflared" in err, err

err = run_case(
    "missing-cloudflared-reference",
    None,
    extra_args=["--cloudflared-license", os.path.join(tmp_out, "does-not-exist-LICENSE")],
)
assert "cloudflared" in err and "missing" in err, err

def drop_sparkle_notice(doc):
    for entry in doc["entries"]:
        if entry["id"] == "sparkle":
            entry.pop("notice", None)

err = run_case("missing-sparkle-notice", lambda p: mutate_json(p, drop_sparkle_notice))
assert "notice" in err, err

def invalid_category(doc):
    doc["entries"][0]["category"] = "unknownCategory"

err = run_case("invalid-category", lambda p: mutate_json(p, invalid_category))
assert "category" in err, err

def drop_unlinked_swift(doc):
    doc.pop("unlinkedSwiftPackages", None)

err = run_case("missing-unlinked-swift-packages", lambda p: mutate_json(p, drop_unlinked_swift))
assert "unlinkedSwiftPackages" in err, err

def duplicate_schema_version_key(path):
    with open(path, encoding="utf-8") as f:
        raw = f.read()
    patched = raw.replace('"schemaVersion": 1,', '"schemaVersion": "bad", "schemaVersion": 1,', 1)
    assert patched != raw
    with open(path, "w", encoding="utf-8") as f:
        f.write(patched)

err = run_case("duplicate-json-key", duplicate_schema_version_key)
assert "duplicate JSON object key" in err, err

def duplicate_sparkle_other_id(doc):
    sp = next(e for e in doc["entries"] if e["id"] == "sparkle")
    copy = dict(sp)
    copy["id"] = "sparkle-duplicate"
    doc["entries"].append(copy)

err = run_case("duplicate-sparkle-different-id", lambda p: mutate_json(p, duplicate_sparkle_other_id))
assert "swiftPackage" in err, err

def truncate_noise_protocol(doc):
    for entry in doc["entries"]:
        if entry["id"] == "noise-protocol":
            entry["licenseText"] = "Public Domain"

err = run_case("truncated-noise-protocol", lambda p: mutate_json(p, truncate_noise_protocol))
assert "noise-protocol" in err, err

import re
import signal
import threading

with open(os.path.join(repo_root, "scripts", "package-host-dmg.sh"), encoding="utf-8") as f:
    pkg_sh = f.read()

trap_match = re.search(
    r"CANCEL_FILE=\"\$WORK_DIR/cancelled\"\nGATE_FIFO=\"\$WORK_DIR/publish\.gate\"\nPUB_PID=\"\"\nPENDING_SIG=\"\"\ncleanup\(\) \{.*?trap 'handle_signal HUP' HUP\n",
    pkg_sh,
    re.S,
)
assert trap_match, "Expected signal supervisor traps in package-host-dmg.sh"

pub_match = re.search(
    r"mkfifo \"\$GATE_FIFO\"\nexec 3<>\"\$GATE_FIFO\"\nPENDING_SIG=\"\"\ntrap 'defer_signal TERM' TERM\ntrap 'defer_signal INT' INT\ntrap 'defer_signal HUP' HUP\npython3 - \"\$OUTPUT_DIR\" \"\$STAGE_OUT\" \"\$DMG_NAME\" \"\$ZIP_NAME\" \"\$CANCEL_FILE\" \"\$GATE_FIFO\" 3>&- <<'PY' &\n(.*?)\nPY\nPUB_PID=\$!\ntrap 'handle_signal TERM' TERM\ntrap 'handle_signal INT' INT\ntrap 'handle_signal HUP' HUP\nif \[ -n \"\$PENDING_SIG\" \]; then\n  handle_signal \"\$PENDING_SIG\"\nfi\nprintf 'G' >&3\nwait \"\$PUB_PID\"\nPUB_PID=\"\"\nexec 3>&-\n",
    pkg_sh,
    re.S,
)
assert pub_match, "Expected gated deferred-launch supervised publish block in package-host-dmg.sh"
pub_code = pub_match.group(1)

pub_dmg = "VetroHost-0.2.0-beta.1.dmg"
pub_zip = "VetroHost-0.2.0-beta.1.zip"
pub_rels = ("Vetro for Mac.app", pub_dmg, pub_dmg + ".sha256", pub_zip, pub_zip + ".sha256")

def make_pub_set(root, tag):
    os.makedirs(os.path.join(root, "Vetro for Mac.app"), exist_ok=True)
    with open(os.path.join(root, "Vetro for Mac.app", "tag.txt"), "w", encoding="utf-8") as f:
        f.write(tag)
    for rel in pub_rels[1:]:
        with open(os.path.join(root, rel), "w", encoding="utf-8") as f:
            f.write(f"{tag}:{rel}")

def read_pub_set(root):
    with open(os.path.join(root, "Vetro for Mac.app", "tag.txt"), encoding="utf-8") as f:
        vals = {"Vetro for Mac.app": f.read()}
    for rel in pub_rels[1:]:
        with open(os.path.join(root, rel), encoding="utf-8") as f:
            vals[rel] = f.read()
    return vals

sigterm_out = os.path.join(tmp_out, "pub-sigterm-out")
sigterm_stage = os.path.join(tmp_out, "pub-sigterm-stage")
os.makedirs(sigterm_out)
os.makedirs(sigterm_stage)
make_pub_set(sigterm_out, "old")
make_pub_set(sigterm_stage, "new")
sigterm_injected = pub_code.replace(
    "def main() -> int:",
    "def main() -> int:\n"
    "    _orig_rename = os.rename\n"
    "    def _sigterm_after_first_backup(a, b):\n"
    "        res = _orig_rename(a, b)\n"
    "        if a.endswith('Vetro for Mac.app') and '/prev/' in b:\n"
    "            os.kill(os.getpid(), signal.SIGTERM)\n"
    "        return res\n"
    "    os.rename = _sigterm_after_first_backup",
    1,
)
sig_proc = subprocess.run(
    ["/usr/bin/python3", "-c", sigterm_injected, sigterm_out, sigterm_stage, pub_dmg, pub_zip, "", ""],
    capture_output=True,
    text=True,
)
assert sig_proc.returncode == -signal.SIGTERM, (sig_proc.returncode, sig_proc.stderr)
assert read_pub_set(sigterm_out) == {
    "Vetro for Mac.app": "new",
    pub_dmg: f"new:{pub_dmg}",
    pub_dmg + ".sha256": f"new:{pub_dmg}.sha256",
    pub_zip: f"new:{pub_zip}",
    pub_zip + ".sha256": f"new:{pub_zip}.sha256",
}, read_pub_set(sigterm_out)
assert not [x for x in os.listdir(sigterm_out) if x.startswith(".vetro-publish.")], os.listdir(sigterm_out)

mkdtemp_out = os.path.join(tmp_out, "pub-mkdtemp-out")
mkdtemp_stage = os.path.join(tmp_out, "pub-mkdtemp-stage")
os.makedirs(mkdtemp_out)
os.makedirs(mkdtemp_stage)
make_pub_set(mkdtemp_out, "old")
make_pub_set(mkdtemp_stage, "new")
mkdtemp_injected = pub_code.replace(
    "def main() -> int:",
    "def main() -> int:\n"
    "    _orig_mkdir = os.mkdir\n"
    "    def _sigterm_on_mkdtemp(path, mode=0o777):\n"
    "        _orig_mkdir(path, mode)\n"
    "        if '.vetro-publish.' in os.path.basename(path):\n"
    "            os.kill(os.getpid(), signal.SIGTERM)\n"
    "    os.mkdir = _sigterm_on_mkdtemp",
    1,
)
mk_proc = subprocess.run(
    ["/usr/bin/python3", "-c", mkdtemp_injected, mkdtemp_out, mkdtemp_stage, pub_dmg, pub_zip, "", ""],
    capture_output=True,
    text=True,
)
assert mk_proc.returncode == -signal.SIGTERM, (mk_proc.returncode, mk_proc.stderr)
assert not [x for x in os.listdir(mkdtemp_out) if x.startswith(".vetro-publish.")], os.listdir(mkdtemp_out)
assert read_pub_set(mkdtemp_out)["Vetro for Mac.app"] == "old"

rb_out = os.path.join(tmp_out, "pub-rb-out")
rb_stage = os.path.join(tmp_out, "pub-rb-stage")
os.makedirs(rb_out)
os.makedirs(rb_stage)
make_pub_set(rb_out, "old")
make_pub_set(rb_stage, "new")
rb_injected = pub_code.replace(
    "def main() -> int:",
    "def main() -> int:\n"
    "    _orig_rename = os.rename\n"
    "    def _fault_restore(a, b):\n"
    "        if a.endswith('.zip') and '/prev/' not in a and '/new/' not in a:\n"
    "            raise OSError('injected zip backup failure')\n"
    "        if '/prev/' in a and a.endswith('.dmg'):\n"
    "            raise OSError('injected dmg restore failure')\n"
    "        return _orig_rename(a, b)\n"
    "    os.rename = _fault_restore",
    1,
)
rb_proc = subprocess.run(
    ["/usr/bin/python3", "-c", rb_injected, rb_out, rb_stage, pub_dmg, pub_zip, "", ""],
    capture_output=True,
    text=True,
)
assert rb_proc.returncode != 0
assert "Backup preserved at " in rb_proc.stderr, rb_proc.stderr
bak_dir = rb_proc.stderr.split("Backup preserved at ", 1)[1].strip().splitlines()[0]
assert os.path.isfile(os.path.join(bak_dir, pub_dmg)), bak_dir

closed_err_out = os.path.join(tmp_out, "pub-closed-err-out")
closed_err_stage = os.path.join(tmp_out, "pub-closed-err-stage")
os.makedirs(closed_err_out)
os.makedirs(closed_err_stage)
make_pub_set(closed_err_out, "old")
make_pub_set(closed_err_stage, "new")
r_fd, w_fd = os.pipe()
os.close(r_fd)
try:
    ce_proc = subprocess.run(
        ["/usr/bin/python3", "-c", rb_injected, closed_err_out, closed_err_stage, pub_dmg, pub_zip, "", ""],
        stdout=subprocess.DEVNULL,
        stderr=w_fd,
    )
finally:
    os.close(w_fd)
assert ce_proc.returncode != 0
preserved_dirs = [x for x in os.listdir(closed_err_out) if x.startswith(".vetro-publish.")]
assert len(preserved_dirs) == 1, preserved_dirs
assert os.path.isfile(os.path.join(closed_err_out, preserved_dirs[0], "prev", pub_dmg))
with open(os.path.join(closed_err_out, "Vetro for Mac.app", "tag.txt"), encoding="utf-8") as f:
    assert f.read() == "old"

import fcntl
import time

prelock_out = os.path.join(tmp_out, "pub-prelock-out")
prelock_stage = os.path.join(tmp_out, "pub-prelock-stage")
prelock_work = os.path.join(tmp_out, "pub-prelock-work")
os.makedirs(prelock_out)
os.makedirs(prelock_stage)
os.makedirs(prelock_work)
make_pub_set(prelock_out, "old")
make_pub_set(prelock_stage, "new")
shell_wrapper = os.path.join(tmp_out, "pub-shell-wrapper.sh")
with open(shell_wrapper, "w", encoding="utf-8") as f:
    f.write("#!/bin/sh\nset -eu\n")
    f.write('OUTPUT_DIR="$1"\nSTAGE_OUT="$2"\nDMG_NAME="$3"\nZIP_NAME="$4"\nWORK_DIR="$5"\n')
    f.write(pkg_sh[trap_match.start():trap_match.end()])
    f.write(pkg_sh[pub_match.start():pub_match.end()].replace("python3 ", "/usr/bin/python3 ", 1))
os.chmod(shell_wrapper, 0o755)
hold_fd = os.open(prelock_out, os.O_RDONLY)
try:
    fcntl.flock(hold_fd, fcntl.LOCK_EX)
    pre_proc = subprocess.Popen(
        [shell_wrapper, prelock_out, prelock_stage, pub_dmg, pub_zip, prelock_work],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        staged = [x for x in os.listdir(prelock_out) if x.startswith(".vetro-publish.")]
        if staged and os.path.isfile(os.path.join(prelock_out, staged[0], "new", pub_zip + ".sha256")):
            break
        time.sleep(0.05)
    pre_proc.terminate()
    pre_proc.wait(timeout=5)
finally:
    fcntl.flock(hold_fd, fcntl.LOCK_UN)
    os.close(hold_fd)
time.sleep(0.2)
assert pre_proc.returncode == -signal.SIGTERM, pre_proc.returncode
assert not [x for x in os.listdir(prelock_out) if x.startswith(".vetro-publish.")], os.listdir(prelock_out)
assert not os.path.exists(prelock_work), prelock_work
assert read_pub_set(prelock_out)["Vetro for Mac.app"] == "old"

gap_out = os.path.join(tmp_out, "pub-gap-out")
gap_stage = os.path.join(tmp_out, "pub-gap-stage")
gap_work = os.path.join(tmp_out, "pub-gap-work")
os.makedirs(gap_out)
os.makedirs(gap_stage)
os.makedirs(gap_work)
make_pub_set(gap_out, "old")
make_pub_set(gap_stage, "new")
gap_block = pkg_sh[pub_match.start():pub_match.end()].replace("python3 ", "/usr/bin/python3 ", 1)
gap_block = gap_block.replace("\nPUB_PID=$!\n", "\nkill -TERM $$\nPUB_PID=$!\n", 1)
gap_wrapper = os.path.join(tmp_out, "pub-gap-wrapper.sh")
with open(gap_wrapper, "w", encoding="utf-8") as f:
    f.write("#!/bin/sh\nset -eu\n")
    f.write('OUTPUT_DIR="$1"\nSTAGE_OUT="$2"\nDMG_NAME="$3"\nZIP_NAME="$4"\nWORK_DIR="$5"\n')
    f.write(pkg_sh[trap_match.start():trap_match.end()])
    f.write(gap_block)
os.chmod(gap_wrapper, 0o755)
gap_proc = subprocess.run(
    [gap_wrapper, gap_out, gap_stage, pub_dmg, pub_zip, gap_work],
    capture_output=True,
    text=True,
    timeout=10,
)
assert gap_proc.returncode == -signal.SIGTERM, (gap_proc.returncode, gap_proc.stderr)
assert not [x for x in os.listdir(gap_out) if x.startswith(".vetro-publish.")], os.listdir(gap_out)
assert not os.path.exists(gap_work), gap_work
assert read_pub_set(gap_out) == {
    "Vetro for Mac.app": "old",
    pub_dmg: f"old:{pub_dmg}",
    pub_dmg + ".sha256": f"old:{pub_dmg}.sha256",
    pub_zip: f"old:{pub_zip}",
    pub_zip + ".sha256": f"old:{pub_zip}.sha256",
}, read_pub_set(gap_out)

boot_work = os.path.join(tmp_out, "pub-boot-work")
os.makedirs(boot_work)
boot_wrapper = os.path.join(tmp_out, "pub-boot-wrapper.sh")
with open(boot_wrapper, "w", encoding="utf-8") as f:
    f.write("#!/bin/sh\nset -eu\n")
    f.write('WORK_DIR="$1"\n')
    f.write(pkg_sh[trap_match.start():trap_match.end()])
    f.write('/usr/bin/python3 -c "import time; print(\'READY\', flush=True); time.sleep(10)" &\nPUB_PID=$!\nwait "$PUB_PID"\n')
os.chmod(boot_wrapper, 0o755)
boot_proc = subprocess.Popen([boot_wrapper, boot_work], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
assert boot_proc.stdout.readline().strip() == "READY"
boot_proc.terminate()
boot_proc.wait(timeout=5)
assert boot_proc.returncode == -signal.SIGTERM, boot_proc.returncode
assert not os.path.exists(boot_work), boot_work

race_out = os.path.join(tmp_out, "pub-race-out")
os.makedirs(race_out)
make_pub_set(race_out, "init")
race_errors = []
def _race_worker(idx):
    st = os.path.join(tmp_out, f"pub-race-stage-{idx}")
    os.makedirs(st)
    make_pub_set(st, f"run-{idx}")
    proc = subprocess.run(
        ["/usr/bin/python3", "-c", pub_code, race_out, st, pub_dmg, pub_zip, "", ""],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        race_errors.append((idx, proc.stderr))
threads = [threading.Thread(target=_race_worker, args=(i,)) for i in range(6)]
for t in threads:
    t.start()
for t in threads:
    t.join()
assert not race_errors, race_errors
final_race = read_pub_set(race_out)
winner = final_race["Vetro for Mac.app"]
assert winner.startswith("run-"), final_race
for rel in pub_rels[1:]:
    assert final_race[rel] == f"{winner}:{rel}", (winner, final_race)
assert not os.path.exists(os.path.join(race_out, "Vetro for Mac.app", "Vetro for Mac.app"))
assert not [x for x in os.listdir(race_out) if x.startswith(".vetro-publish.")], os.listdir(race_out)
PY
ZIP_SHORT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$UNZIP_DIR/Vetro for Mac.app/Contents/Info.plist")
ZIP_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$UNZIP_DIR/Vetro for Mac.app/Contents/Info.plist")
test "$ZIP_SHORT" = "0.2.0-beta.1"
test "$ZIP_BUILD" = "200201"

SIGN_UPDATE_BIN=$(find "$DERIVED_DATA" -path "*artifacts/sparkle/Sparkle/bin/sign_update" -type f | head -n 1)
test -x "$SIGN_UPDATE_BIN"

python3 -c 'import base64, os; print(base64.b64encode(os.urandom(32)).decode())' > "$TMP_OUT/ed.priv"
python3 -c 'import base64, os; print(base64.b64encode(os.urandom(32)).decode())' > "$TMP_OUT/other.priv"

derive_pub() {
  swift - "$1" <<'SWIFT'
import CryptoKit
import Foundation
let raw = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let seed = Data(base64Encoded: raw) else { exit(1) }
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
}

PUB_KEY=$(derive_pub "$TMP_OUT/ed.priv")
OTHER_PUB_KEY=$(derive_pub "$TMP_OUT/other.priv")

"$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.1.0 \
  --build-number 100999 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.1.0/VetroHost-0.1.0.zip" \
  --release-notes-json "$REPO_ROOT/scripts/host-release-notes.json" \
  --channel stable \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/appcast.xml"

cp "$TMP_OUT/appcast.xml" "$TMP_OUT/appcast-v1.xml"

"$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --existing-appcast "$TMP_OUT/appcast.xml" \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/appcast.xml"

"$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --existing-appcast "$TMP_OUT/appcast.xml" \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/appcast.xml"

python3 - "$TMP_OUT/appcast.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

NS = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
root = ET.parse(sys.argv[1]).getroot()
assert root.findtext("./channel/title") == "Vetro for Mac Updates", root.findtext("./channel/title")
assert root.findtext("./channel/description") == "Signed releases for Vetro for Mac on macOS 27."
items = root.findall("./channel/item")
assert len(items) == 2, f"Expected 2 unique items, got {len(items)}"
channels = []
for item in items:
    assert item.findtext("sparkle:minimumSystemVersion", namespaces=NS) == "27.0"
    assert item.find("sparkle:releaseNotesLink", NS) is None
    description = item.find("description")
    assert description is not None and description.text, "Missing inline update notes"
    assert description.get("{%s}format" % NS["sparkle"]) == "plain-text"
    chan = item.findtext("sparkle:channel", namespaces=NS) or "stable"
    short = item.findtext("sparkle:shortVersionString", namespaces=NS)
    channels.append((chan, short))
assert ("stable", "0.1.0") in channels, f"Stable item lost: {channels}"
assert ("beta", "0.2.0-beta.1") in channels, f"Beta item missing: {channels}"
PY

if "$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$OTHER_PUB_KEY" \
  --output "$TMP_OUT/bad-key-appcast.xml" >/dev/null 2>&1; then
  echo "Expected mismatched Sparkle public key to fail" >&2
  exit 1
fi

printf '<rss><broken' > "$TMP_OUT/corrupt.xml"
if "$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --existing-appcast "$TMP_OUT/corrupt.xml" \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/corrupt-out.xml" >/dev/null 2>&1; then
  echo "Expected corrupt existing appcast XML to fail closed" >&2
  exit 1
fi

REMOTE_BARE="$TMP_OUT/appcast-remote.git"
WORK_CLONE="$TMP_OUT/appcast-work"
git init --bare -b main "$REMOTE_BARE" >/dev/null 2>&1
git clone "$REMOTE_BARE" "$WORK_CLONE" >/dev/null 2>&1
git -C "$WORK_CLONE" config user.name "test-bot"
git -C "$WORK_CLONE" config user.email "test@example.com"
printf 'readme\n' > "$WORK_CLONE/README.md"
git -C "$WORK_CLONE" add README.md
git -C "$WORK_CLONE" commit -m "init main" >/dev/null 2>&1
MAIN_SHA=$(git -C "$WORK_CLONE" rev-parse HEAD)
git -C "$WORK_CLONE" tag appcast "$MAIN_SHA"
git -C "$WORK_CLONE" push origin main refs/tags/appcast >/dev/null 2>&1

"$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/appcast-v1.xml" \
  --version v0.1.0

FIRST_COMMIT=$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)
test "$(git --git-dir="$REMOTE_BARE" rev-list --count refs/heads/sparkle-appcast)" -eq 1
test -z "$(git --git-dir="$REMOTE_BARE" show --no-patch --format=%P refs/heads/sparkle-appcast)"
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/tags/appcast)" = "$MAIN_SHA"
test "$(git --git-dir="$REMOTE_BARE" ls-tree --name-only refs/heads/sparkle-appcast)" = "appcast.xml"
git --git-dir="$REMOTE_BARE" show refs/heads/sparkle-appcast:appcast.xml > "$TMP_OUT/published-v1.xml"
cmp -s "$TMP_OUT/appcast-v1.xml" "$TMP_OUT/published-v1.xml"
test "$(git -C "$WORK_CLONE" rev-parse HEAD)" = "$MAIN_SHA"
test -z "$(git -C "$WORK_CLONE" status --porcelain)"

"$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/appcast-v1.xml" \
  --version v0.1.0
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)" = "$FIRST_COMMIT"

"$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/appcast.xml" \
  --version v0.2.0-beta.1

SECOND_COMMIT=$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)
test "$SECOND_COMMIT" != "$FIRST_COMMIT"
test "$(git --git-dir="$REMOTE_BARE" rev-list --count refs/heads/sparkle-appcast)" -eq 2
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast^)" = "$FIRST_COMMIT"
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/tags/appcast)" = "$MAIN_SHA"
git --git-dir="$REMOTE_BARE" show refs/heads/sparkle-appcast:appcast.xml > "$TMP_OUT/published-v2.xml"
cmp -s "$TMP_OUT/appcast.xml" "$TMP_OUT/published-v2.xml"

git --git-dir="$REMOTE_BARE" update-ref refs/tags/sparkle-appcast "$MAIN_SHA"
"$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/appcast-v1.xml" \
  --version v0.2.0-beta.2
THIRD_COMMIT=$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast^)" = "$SECOND_COMMIT"
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/tags/sparkle-appcast)" = "$MAIN_SHA"

if "$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/corrupt.xml" \
  --version v0.2.0-beta.3 >/dev/null 2>&1; then
  echo "Expected malformed appcast XML publish to fail" >&2
  exit 1
fi
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)" = "$THIRD_COMMIT"

printf '<?xml version="1.0"?><rss version="2.0"><channel><title>Bad</title><item><sparkle:version xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">1</sparkle:version><sparkle:shortVersionString xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">1.0.0</sparkle:shortVersionString><enclosure url="https://example.com/a.zip" length="10" type="application/octet-stream" /></item></channel></rss>\n' > "$TMP_OUT/unsigned-appcast.xml"
if "$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/unsigned-appcast.xml" \
  --version v0.2.0-beta.3 >/dev/null 2>&1; then
  echo "Expected unsigned appcast XML publish to fail" >&2
  exit 1
fi
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)" = "$THIRD_COMMIT"

if "$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --branch release/1.0 \
  --appcast "$TMP_OUT/appcast.xml" \
  --version v0.2.0-beta.3 >/dev/null 2>&1; then
  echo "Expected custom --branch argument to be rejected" >&2
  exit 1
fi

"$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --pub-date "Mon, 14 Dec 2026 12:00:00 GMT" \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/snapshot-beta1.xml"

if "$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote "$TMP_OUT/missing-remote.git" \
  --appcast "$TMP_OUT/snapshot-beta1.xml" \
  --version v0.2.0-beta.1 >/dev/null 2>&1; then
  echo "Expected failed push to missing remote to exit non-zero" >&2
  exit 1
fi
test "$(git --git-dir="$REMOTE_BARE" rev-parse refs/heads/sparkle-appcast)" = "$THIRD_COMMIT"

"$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.2 \
  --build-number 200202 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.2/VetroHost-0.2.0-beta.2.zip" \
  --channel beta \
  --existing-appcast "$TMP_OUT/appcast-v1.xml" \
  --ed-key-file "$TMP_OUT/ed.priv" \
  --sign-update-bin "$SIGN_UPDATE_BIN" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/newer-beta2.xml"

"$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/newer-beta2.xml" \
  --version v0.2.0-beta.2

git --git-dir="$REMOTE_BARE" show refs/heads/sparkle-appcast:appcast.xml > "$TMP_OUT/live-before-resume.xml"
python3 - "$TMP_OUT/live-before-resume.xml" "$TMP_OUT/notes.json" <<'PY'
import json
import sys
import xml.etree.ElementTree as ET

feed = ET.parse(sys.argv[1])
sp = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
for item in feed.findall("./channel/item"):
    item.remove(item.find("description"))
    version = item.findtext(sp + "shortVersionString")
    link = ET.SubElement(item, sp + "releaseNotesLink")
    link.text = f"https://github.com/comonadhq/vetro/releases/tag/v{version}"
ET.indent(feed, space="  ")
feed.write(sys.argv[1])
with open(sys.argv[2], "w", encoding="utf-8") as output:
    json.dump({"0.2.0-beta.1": ["A & B", "Use <Return>."], "0.2.0-beta.2": ["Newer beta."]}, output)
PY

"$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --existing-appcast "$TMP_OUT/live-before-resume.xml" \
  --signed-snapshot-appcast "$TMP_OUT/snapshot-beta1.xml" \
  --release-notes-json "$TMP_OUT/notes.json" \
  --public-key "$PUB_KEY" \
  --output "$TMP_OUT/resumed-appcast.xml"

"$REPO_ROOT/scripts/publish-host-appcast-branch.sh" \
  --repo "$WORK_CLONE" \
  --remote origin \
  --appcast "$TMP_OUT/resumed-appcast.xml" \
  --version v0.2.0-beta.1

git --git-dir="$REMOTE_BARE" show refs/heads/sparkle-appcast:appcast.xml > "$TMP_OUT/live-after-resume.xml"
python3 - "$TMP_OUT/live-after-resume.xml" "$TMP_OUT/snapshot-beta1.xml" "$TMP_OUT/live-before-resume.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

NS = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
root = ET.parse(sys.argv[1]).getroot()
items = root.findall("./channel/item")
order = [
    (
        item.findtext("sparkle:channel", namespaces=NS) or "stable",
        item.findtext("sparkle:shortVersionString", namespaces=NS),
        item.findtext("pubDate"),
    )
    for item in items
]
assert [(c, v) for c, v, _ in order] == [
    ("stable", "0.1.0"),
    ("beta", "0.2.0-beta.2"),
    ("beta", "0.2.0-beta.1"),
], f"Unexpected resumed channel ordering: {order}"
assert order[2][2] == "Mon, 14 Dec 2026 12:00:00 GMT", order[2]
snapshot = ET.parse(sys.argv[2]).find("./channel/item")
stable, newer = ET.parse(sys.argv[3]).findall("./channel/item")
assert ET.tostring(items[0]) == ET.tostring(stable), "Beta publication changed the stable item"
assert items[2].findtext("description") == "A & B\n\nUse <Return>."
assert items[1].findtext("description") == "Newer beta."
for item in items[1:]:
    assert item.find("sparkle:releaseNotesLink", NS) is None
    assert item.find("description").get("{%s}format" % NS["sparkle"]) == "plain-text"
for item, original in zip(items, (stable, newer, snapshot)):
    assert item.find("enclosure").attrib == original.find("enclosure").attrib
PY

if "$REPO_ROOT/scripts/generate-host-appcast.sh" \
  --archive "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --download-url "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.1/VetroHost-0.2.0-beta.1.zip" \
  --channel beta \
  --signed-snapshot-appcast "$TMP_OUT/snapshot-beta1.xml" \
  --public-key "$OTHER_PUB_KEY" \
  --output "$TMP_OUT/bad-resume.xml" >/dev/null 2>&1; then
  echo "Expected resumed snapshot with wrong public key to fail" >&2
  exit 1
fi

DMG_SHA=$(awk '{print $1}' "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg.sha256")
"$REPO_ROOT/scripts/generate-homebrew-cask.sh" \
  --version 0.2.0-beta.1 \
  --sha256 "$DMG_SHA" \
  --channel beta \
  --dmg "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg" \
  --output "$TMP_OUT/vetro-host@beta.rb"
grep -q 'cask "vetro-host@beta" do' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'name "Vetro for Mac"' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'desc "End-to-end encrypted host for Vetro remote control"' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'app "Vetro for Mac.app"' "$TMP_OUT/vetro-host@beta.rb"
if grep -E '^[[:space:]]*desc ' "$TMP_OUT/vetro-host@beta.rb" | grep -Eqi '\b(macOS|Mac( ?OS( ?X)?)?|OS ?X)\b'; then
  echo "Homebrew cask desc must not contain a platform word" >&2
  exit 1
fi
grep -q 'auto_updates true' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'conflicts_with cask: "vetro-host"' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'depends_on macos: :golden_gate' "$TMP_OUT/vetro-host@beta.rb"
for folder in uk.co.comonad.vetro.host Vetro VetroHost; do
  grep -qF "\"~/Library/Application Support/$folder\"," "$TMP_OUT/vetro-host@beta.rb" || {
    echo "The zap list of the cask leaves the folder $folder" >&2
    exit 1
  }
done

"$REPO_ROOT/scripts/generate-homebrew-cask.sh" \
  --version 1.0.0 \
  --sha256 "$DMG_SHA" \
  --channel stable \
  --output "$TMP_OUT/vetro-host.rb"
grep -q 'cask "vetro-host" do' "$TMP_OUT/vetro-host.rb"
grep -q 'name "Vetro for Mac"' "$TMP_OUT/vetro-host.rb"
grep -q 'desc "End-to-end encrypted host for Vetro remote control"' "$TMP_OUT/vetro-host.rb"
grep -q 'conflicts_with cask: "vetro-host@beta"' "$TMP_OUT/vetro-host.rb"
grep -q 'depends_on macos: :golden_gate' "$TMP_OUT/vetro-host.rb"
if grep -q 'verified:' "$TMP_OUT/vetro-host.rb"; then
  echo "Homebrew warns about the verified parameter of a cask" >&2
  exit 1
fi

if "$REPO_ROOT/scripts/generate-homebrew-cask.sh" \
  --version 0.2.0-beta.1 \
  --sha256 "$DMG_SHA" \
  --channel stable \
  --output "$TMP_OUT/bad-stable.rb" >/dev/null 2>&1; then
  echo "Expected prerelease version in stable Cask to fail" >&2
  exit 1
fi

if "$REPO_ROOT/scripts/generate-homebrew-cask.sh" \
  --version 1.0.0 \
  --sha256 "not-a-sha" \
  --channel stable \
  --output "$TMP_OUT/bad-sha.rb" >/dev/null 2>&1; then
  echo "Expected invalid SHA-256 in Cask to fail" >&2
  exit 1
fi

RUBY_BIN="/usr/bin/ruby"
if [ ! -x "$RUBY_BIN" ]; then
  RUBY_BIN="ruby"
fi
"$RUBY_BIN" -ryaml -e '
  doc = YAML.safe_load(File.read(ARGV[0]))
  perms = doc["permissions"] || {}
  raise "missing contents:write" unless perms["contents"] == "write"
  raise "missing id-token:write" unless perms["id-token"] == "write"
  raise "missing attestations:write" unless perms["attestations"] == "write"
  conc = doc["concurrency"] || {}
  raise "missing serialized concurrency" unless conc["group"] == "release-host-dmg" && conc["cancel-in-progress"] == false
  steps = doc.dig("jobs", "release-host", "steps") || []
  checkout = steps.find { |s| s["uses"]&.start_with?("actions/checkout@") }
  raise "checkout must not override ref away from workflow OIDC tag ref" if checkout.dig("with", "ref")
  parse_step = steps.find { |s| s["name"].to_s.include?("Parse SemVer tag") }
  raise "parse step must enforce refs/tags/ and GITHUB_SHA" unless parse_step["run"].to_s.include?("refs/tags/*") && parse_step["run"].to_s.include?("GITHUB_SHA")
  generate_idx = steps.index { |s| s["name"].to_s.include?("Generate and verify multi-channel Sparkle appcast") }
  resume_check_idx = steps.index { |s| s["name"].to_s.include?("Check whether immutable GitHub Release already exists") }
  resume_dl_idx = steps.index { |s| s["name"].to_s.include?("Download published immutable release assets for resume") }
  cask_push_idx = steps.index { |s| s["name"].to_s.include?("Update comonadhq/homebrew-tap Cask") }
  attest_idx = steps.index { |s| s["uses"] == "actions/attest@v4" }
  publish_idx = steps.index { |s| s["name"].to_s.include?("Publish GitHub Release") }
  secrets_idx = steps.index { |s| s["name"].to_s.include?("Validate required release secrets") }
  package_idx = steps.index { |s| s["name"].to_s.include?("Package, sign inside-out") }
  raise "missing required workflow steps" unless resume_check_idx && resume_dl_idx && generate_idx && attest_idx && publish_idx && secrets_idx && package_idx && cask_push_idx
  raise "secrets must validate before packaging" unless secrets_idx < package_idx
  raise "SLSA attestation must run before release publication" unless attest_idx < publish_idx
  raise "resume download must run before appcast generation" unless resume_dl_idx < generate_idx
  all_runs = steps.map { |s| s["run"].to_s }.join("\n")
  if all_runs.match?(/gh\s+release\s+(?:view|upload|edit|create)\s+["'"'"']?appcast\b/)
    raise "release workflow must never mutate or create the immutable appcast GitHub Release"
  end
  generate_run = steps[generate_idx]["run"].to_s
  raise "appcast generation must read refs/heads/sparkle-appcast first" unless generate_run.include?("refs/heads/sparkle-appcast")
  raise "appcast generation must keep one-time fallback to legacy appcast release" unless generate_run.include?("releases/tags/appcast")
  raise "appcast generation must support resuming from published snapshot" unless generate_run.include?("--signed-snapshot-appcast")
  raise "the updater needs inline notes" unless generate_run.include?("--release-notes-json") && !generate_run.include?("--release-notes-url")
  publish_run = steps[publish_idx]["run"].to_s
  raise "release workflow title must use Vetro for Mac" unless publish_run.include?("--title \"Vetro for Mac $TAG\"")
  raise "release workflow must publish dist/appcast.xml to sparkle-appcast branch" unless publish_run.include?("./scripts/publish-host-appcast-branch.sh") && publish_run.include?("--appcast dist/appcast.xml") && !publish_run.include?("--branch")
  raise "release workflow must skip release mutation when resuming immutable release" unless publish_run.include?("RESUME_IMMUTABLE_RELEASE") && publish_run.include?(".immutable")
  raise "release workflow must not contain Vetro Host" if publish_run.include?("Vetro Host")
  cask_push_run = steps[cask_push_idx]["run"].to_s
  raise "homebrew tap update must not downgrade a newer cask version" unless cask_push_run.include?("EXISTING_CASK_BUILD") && cask_push_run.include?("-gt \"$BUILD_NUMBER\"")
  steps.each do |s|
    next unless s["run"]
    IO.popen(["bash", "-n"], "w") { |io| io.write(s["run"]) }
    raise "bash syntax error in step #{s["name"]}" unless $?.success?
  end
' "$REPO_ROOT/.github/workflows/release-host-dmg.yml"

echo "VetroHost Release settings, SemVer DMG/ZIP packaging, Sparkle appcast, Homebrew Cask, and workflow verified."
