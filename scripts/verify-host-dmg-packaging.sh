#!/bin/sh
# [control:host-dmg-packaging] [control:host-appcast-channels] [control:host-homebrew-cask] [control:host-release-workflow] [control:host-packaging-app-names]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

for script in \
  "$REPO_ROOT/scripts/parse-release-version.sh" \
  "$REPO_ROOT/scripts/package-host-dmg.sh" \
  "$REPO_ROOT/scripts/generate-host-appcast.sh" \
  "$REPO_ROOT/scripts/generate-homebrew-cask.sh"; do
  test -x "$script"
done

xcodegen generate --project apps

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
assert_setting_in "$RELEASE_SETTINGS" "VETRO_SPARKLE_FEED_URL" "https://github.com/comonadhq/vetro/releases/download/appcast/appcast.xml"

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

"$REPO_ROOT/scripts/package-host-dmg.sh" \
  --unsigned \
  --version 0.2.0-beta.1 \
  --build-number 200201 \
  --output-dir "$TMP_OUT" \
  --derived-data "$DERIVED_DATA"

test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg"
test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg.sha256"
test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.zip"
test -f "$TMP_OUT/VetroHost-0.2.0-beta.1.zip.sha256"
(cd "$TMP_OUT" && shasum -a 256 -c VetroHost-0.2.0-beta.1.dmg.sha256)
(cd "$TMP_OUT" && shasum -a 256 -c VetroHost-0.2.0-beta.1.zip.sha256)

hdiutil attach "$TMP_OUT/VetroHost-0.2.0-beta.1.dmg" -mountpoint "$MOUNT_POINT" -nobrowse -readonly -quiet
test -d "$MOUNT_POINT/VetroHost.app"
test -L "$MOUNT_POINT/Applications"
test -f "$MOUNT_POINT/VetroHost.app/Contents/Resources/Assets.car"
test -f "$MOUNT_POINT/VetroHost.app/Contents/Resources/AppIcon.icns"
test -d "$MOUNT_POINT/VetroHost.app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc"
test -d "$MOUNT_POINT/VetroHost.app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc"
test -f "$MOUNT_POINT/VetroHost.app/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate"
test -d "$MOUNT_POINT/VetroHost.app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app"

DMG_VOLNAME=$(diskutil info -plist "$MOUNT_POINT" | plutil -extract VolumeName raw -)
test "$DMG_VOLNAME" = "Vetro for Mac"
DMG_DISPLAY_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleDisplayName" "$MOUNT_POINT/VetroHost.app/Contents/Info.plist")
test "$DMG_DISPLAY_NAME" = "Vetro for Mac"
DMG_SHORT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MOUNT_POINT/VetroHost.app/Contents/Info.plist")
DMG_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$MOUNT_POINT/VetroHost.app/Contents/Info.plist")
test "$DMG_SHORT" = "0.2.0-beta.1"
test "$DMG_BUILD" = "200201"

ditto -x -k "$TMP_OUT/VetroHost-0.2.0-beta.1.zip" "$UNZIP_DIR"
test -d "$UNZIP_DIR/VetroHost.app/Contents/Frameworks/Sparkle.framework"
ZIP_SHORT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$UNZIP_DIR/VetroHost.app/Contents/Info.plist")
ZIP_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$UNZIP_DIR/VetroHost.app/Contents/Info.plist")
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
  --channel stable \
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
assert root.findtext("./channel/description") == "Signed releases for Vetro for Mac on macOS 26."
items = root.findall("./channel/item")
assert len(items) == 2, f"Expected 2 unique items, got {len(items)}"
channels = []
for item in items:
    assert item.findtext("sparkle:minimumSystemVersion", namespaces=NS) == "26.0"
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
grep -q 'app "VetroHost.app"' "$TMP_OUT/vetro-host@beta.rb"
if grep -E '^[[:space:]]*desc ' "$TMP_OUT/vetro-host@beta.rb" | grep -Eqi '\b(macOS|Mac( ?OS( ?X)?)?|OS ?X)\b'; then
  echo "Homebrew cask desc must not contain a platform word" >&2
  exit 1
fi
grep -q 'auto_updates true' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'conflicts_with cask: "vetro-host"' "$TMP_OUT/vetro-host@beta.rb"
grep -q 'depends_on macos: ">= :tahoe"' "$TMP_OUT/vetro-host@beta.rb"

"$REPO_ROOT/scripts/generate-homebrew-cask.sh" \
  --version 1.0.0 \
  --sha256 "$DMG_SHA" \
  --channel stable \
  --output "$TMP_OUT/vetro-host.rb"
grep -q 'cask "vetro-host" do' "$TMP_OUT/vetro-host.rb"
grep -q 'name "Vetro for Mac"' "$TMP_OUT/vetro-host.rb"
grep -q 'desc "End-to-end encrypted host for Vetro remote control"' "$TMP_OUT/vetro-host.rb"
if grep -q 'conflicts_with' "$TMP_OUT/vetro-host.rb"; then
  echo "Stable Cask must not include conflicts_with" >&2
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
  attest_idx = steps.index { |s| s["uses"] == "actions/attest@v4" }
  publish_idx = steps.index { |s| s["name"].to_s.include?("Publish GitHub Release") }
  secrets_idx = steps.index { |s| s["name"].to_s.include?("Validate required release secrets") }
  package_idx = steps.index { |s| s["name"].to_s.include?("Package, sign inside-out") }
  raise "missing required workflow steps" unless attest_idx && publish_idx && secrets_idx && package_idx
  raise "secrets must validate before packaging" unless secrets_idx < package_idx
  raise "SLSA attestation must run before release publication" unless attest_idx < publish_idx
  publish_run = steps[publish_idx]["run"].to_s
  raise "release workflow titles must use Vetro for Mac" unless publish_run.include?("--title \"Vetro for Mac $TAG\"") && publish_run.include?("--title \"Vetro for Mac Sparkle Appcast\"")
  appcast_upload_branch = publish_run[/if gh release view appcast.*?\n(.*?)\n\s*else\b/m, 1].to_s
  raise "release workflow must edit existing appcast title and notes" unless appcast_upload_branch.include?("gh release edit appcast") && appcast_upload_branch.include?("--title \"Vetro for Mac Sparkle Appcast\"") && appcast_upload_branch.include?("--notes \"Shared Sparkle 2 appcast feed for stable and beta Vetro for Mac releases.\"")
  raise "release workflow must not contain Vetro Host" if publish_run.include?("Vetro Host")
  steps.each do |s|
    next unless s["run"]
    IO.popen(["bash", "-n"], "w") { |io| io.write(s["run"]) }
    raise "bash syntax error in step #{s["name"]}" unless $?.success?
  end
' "$REPO_ROOT/.github/workflows/release-host-dmg.yml"

echo "VetroHost Release settings, SemVer DMG/ZIP packaging, Sparkle appcast, Homebrew Cask, and workflow verified."
