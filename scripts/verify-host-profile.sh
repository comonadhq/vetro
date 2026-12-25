#!/bin/sh
# [control:host-profile-refused] [control:host-profile-signature] [control:host-launch-check] [control:host-profile-build-publishes-nothing] [control:host-debug-build-no-entitlement]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/vetro-host-profile.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

python3 - "$REPO_ROOT" "$WORK" <<'PY'
import base64
import datetime
import hashlib
import os
import plistlib
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

root, work = Path(sys.argv[1]), Path(sys.argv[2])
check = root / "scripts/check-host-profile.py"
entitlements = root / "apps/HostMac/VetroHost.entitlements"
declared = plistlib.loads(entitlements.read_bytes())
APP_ID = "2NXKTJVY86.uk.co.comonad.vetro.host"
HID = "com.apple.developer.hid.virtual.device"
assert declared == {
    "com.apple.application-identifier": APP_ID,
    "com.apple.developer.team-identifier": "2NXKTJVY86",
    HID: True,
}, declared


def certificate(name):
    key, pem = work / f"{name}.key", work / f"{name}.pem"
    subprocess.run(
        ["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30",
         "-subj", "/CN=Developer ID Application: Test", "-keyout", key, "-out", pem],
        check=True, capture_output=True,
    )
    der = subprocess.run(["/usr/bin/openssl", "x509", "-in", pem, "-outform", "DER"], check=True, capture_output=True)
    return key, pem, der.stdout


key, pem, release = certificate("release")
_, _, older = certificate("older")
release_sha1 = hashlib.sha1(release).hexdigest()
in_a_year = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) + datetime.timedelta(days=365)


def profile(name, permitted=None, **changes):
    document = {
        "Entitlements": {**declared, "keychain-access-groups": ["2NXKTJVY86.*"], **(permitted or {})},
        "ProvisionsAllDevices": True,
        "ExpirationDate": in_a_year,
        "DeveloperCertificates": [older, release],
        **changes,
    }
    document["Entitlements"] = {k: v for k, v in document["Entitlements"].items() if v is not None}
    plain, signed = work / f"{name}.plist", work / f"{name}.provisionprofile"
    plain.write_bytes(plistlib.dumps(document))
    subprocess.run(
        ["/usr/bin/openssl", "smime", "-sign", "-nodetach", "-binary", "-signer", pem, "-inkey", key,
         "-outform", "DER", "-in", plain, "-out", signed],
        check=True, capture_output=True,
    )
    return signed


def run(path, *extra, signer=None):
    environment = dict(os.environ)
    if signer:
        tools = work / f"tools-{hashlib.sha1(signer).hexdigest()}"
        tools.mkdir(exist_ok=True)
        (tools / "signer.der").write_bytes(signer)
        fake = tools / "codesign"
        fake.write_text(
            '#!/bin/sh\ncase "$2" in\n'
            f'  --extract-certificates=*) cp "{tools}/signer.der" "${{2#*=}}0" ;;\n'
            '  *) exec /usr/bin/codesign "$@" ;;\nesac\n'
        )
        fake.chmod(0o755)
        environment["PATH"] = f"{tools}:{environment['PATH']}"
    return subprocess.run(
        [check, "--profile", path, "--entitlements", entitlements, "--certificate-sha1", release_sha1, *extra],
        capture_output=True, text=True, env=environment,
    )


good = profile("good")
assert run(good).returncode == 0, run(good).stderr
bad = {
    "app-id": (profile("app-id", {"com.apple.application-identifier": "2NXKTJVY86.*"}), "is not for 2NXKTJVY86.uk"),
    "certificate": (profile("certificate", DeveloperCertificates=[]), "does not list the release certificate"),
    "older-certificate": (profile("older", DeveloperCertificates=[older]), "does not list the release certificate"),
    "hid": (profile("hid", {HID: None}), "does not permit " + HID),
    "devices": (profile("devices", ProvisionsAllDevices=False), "not for all devices"),
    "expiry": (profile("expiry", ExpirationDate=datetime.datetime(2026, 1, 1)), "past its expiry date"),
    "team": (profile("team", {"com.apple.developer.team-identifier": "OTHERTEAM1"}), "not for the team"),
}
unsigned = work / "plain.provisionprofile"
unsigned.write_bytes(plistlib.dumps({"Entitlements": declared}))
bad["unsigned"] = (unsigned, "not a signed profile")
for name, (path, reason) in bad.items():
    result = run(path)
    assert result.returncode == 1 and reason in result.stderr, (name, result.returncode, result.stderr)

package = root / "scripts/package-host-dmg.sh"
for path, arguments, reason in [
    (good, (), "does not list the release certificate"),
    (good, ("--unsigned",), "Cannot put a profile into an unsigned app"),
    ("", (), "not a signed profile"),
]:
    out = work / "never-made"
    result = subprocess.run(
        [package, "--provisioning-profile", path, "--output-dir", out, *arguments], capture_output=True, text=True
    )
    assert result.returncode != 0 and reason in result.stderr and not out.exists(), (result.returncode, result.stderr)


def app(name, text, seconds=30, status=0):
    bundle = work / f"{name}.app"
    macos = bundle / "Contents/MacOS"
    macos.mkdir(parents=True)
    source = work / f"{name}.c"
    source.write_text(
        '#include <stdio.h>\n#include <unistd.h>\nint main(void) { puts("%s"); sleep(%d); return %d; }\n'
        % (text, seconds, status)
    )
    subprocess.run(["/usr/bin/cc", "-o", macos / "VetroHost", source], check=True)
    info = {"CFBundleExecutable": "VetroHost", "CFBundleIdentifier": f"uk.co.comonad.vetro.test.{name}"}
    (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    return bundle


def sign(bundle, *options):
    subprocess.run(["codesign", "--force", "--sign", "-", *options, bundle], check=True, capture_output=True)


rule = "A newer version moved the record to the Data Protection Keychain"
source = (root / "apps/HostMac/Security/SystemKeychainRecordBackend.swift").read_text()
assert rule in source
ready, early = app("ready", rule), app("early", "an earlier app")
assert run(good, "--app", ready).returncode == 0
result = run(good, "--app", early)
assert result.returncode == 1 and "loses each Pairing" in result.stderr, result.stderr

sign(ready)
assert "does not hold the profile" in run(good, "--signed-app", ready).stderr
(ready / "Contents/embedded.provisionprofile").write_bytes(good.read_bytes())
sign(ready)
assert "exactly the 3 entitlements" in run(good, "--signed-app", ready).stderr
sign(ready, "--entitlements", entitlements)
assert "certificate that expires on 1 January 2028 did not sign" in run(good, "--signed-app", ready).stderr
assert "did not sign" in run(good, "--signed-app", ready, signer=older).stderr
result = run(good, "--signed-app", ready, signer=release)
assert result.returncode == 0, result.stderr

launch = root / "scripts/check-host-launch.sh"
sign(early)
assert subprocess.run([launch, early, "1"], capture_output=True).returncode == 0
stops = app("stops", "an app that stops", seconds=0, status=3)
result = subprocess.run([launch, stops, "20"], capture_output=True, text=True)
assert result.returncode == 1 and "stopped with exit 3" in result.stderr, (result.returncode, result.stderr)
if "enabled" in subprocess.run(["csrutil", "status"], capture_output=True, text=True).stdout:
    result = subprocess.run([launch, ready, "20"], capture_output=True, text=True)
    assert result.returncode == 1 and "stopped with exit" in result.stderr, (result.returncode, result.stderr)
    print("macOS stops an app that has the entitlement and no real profile.")
else:
    print("System Integrity Protection is off, so macOS does not judge the entitlement here.")
result = subprocess.run([launch, "/Applications/Utilities", "1"], capture_output=True, text=True)
assert result.returncode == 1 and "Refused to start an installed app" in result.stderr, result.stderr


def nested(folder, name, info=None, executable="VetroHost"):
    bundle = folder / name
    place = bundle / "Contents/MacOS" if info else bundle
    place.mkdir(parents=True)
    shutil.copy(ready / "Contents/MacOS/VetroHost", place / executable)
    if info:
        (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": executable, **info}))
    return bundle


def archived(text):
    bundle = app(f"archive-{len(text)}", text)
    version = {"CFBundleShortVersionString": "1.0.1", "CFBundleVersion": "1000199", "CFBundlePackageType": "APPL"}
    info = {"CFBundleExecutable": "VetroHost", "CFBundleIdentifier": "uk.co.comonad.vetro.test.archive", **version}
    info["SUPublicEDKey"] = base64.b64encode(bytes(32)).decode()
    (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    nested(bundle / "Contents/Library/LoginItems", "VetroKeeper.app", {"CFBundleIdentifier": "test.keeper"})
    framework = bundle / "Contents/Frameworks/Sparkle.framework"
    inside = nested(framework / "Versions", "B", executable="Sparkle")
    shutil.copy(inside / "Sparkle", inside / "Autoupdate")
    nested(inside, "Updater.app", {"CFBundleIdentifier": "test.updater"})
    for service in ("Installer", "Downloader"):
        details = {"CFBundleIdentifier": f"test.{service}", "CFBundlePackageType": "XPC!"}
        nested(inside / "XPCServices", f"{service}.xpc", details)
    (inside / "Resources").mkdir()
    details = {"CFBundleExecutable": "Sparkle", "CFBundleIdentifier": "test.sparkle", "CFBundlePackageType": "FMWK"}
    (inside / "Resources/Info.plist").write_bytes(plistlib.dumps(details))
    (framework / "Versions/Current").symlink_to("B")
    for link in ("Sparkle", "Resources", "Autoupdate", "Updater.app", "XPCServices"):
        (framework / link).symlink_to(f"Versions/Current/{link}")
    return bundle


def package_run(name, bundle, signer, *options, folder=None):
    copy = work / f"repo-{name}"
    (copy / "apps/HostMac").mkdir(parents=True)
    (copy / "apps/Vetro.xcodeproj").mkdir()
    (copy / "scripts").mkdir()
    shutil.copy(entitlements, copy / "apps/HostMac")
    for script in ("package-host-dmg.sh", "parse-release-version.sh", "check-host-profile.py"):
        shutil.copy(root / "scripts" / script, copy / "scripts")
    changed = copy / "scripts/check-host-profile.py"
    changed.write_text(changed.read_text().replace("f27b44d5ae32ff2d83af54447e74ae5b985bd61f", release_sha1))
    (copy / "scripts/package-host-notices.py").write_text(
        "import pathlib, sys\n"
        "place = pathlib.Path(sys.argv[sys.argv.index('--app') + 1]) / 'Contents/Resources'\n"
        "place.mkdir(exist_ok=True)\n"
        "(place / 'THIRD-PARTY-NOTICES.txt').write_text('notices')\n"
    )
    tools = copy / "tools"
    tools.mkdir()
    (tools / "signer.der").write_bytes(signer)
    (tools / "xcodebuild").write_text(
        "#!/bin/sh\nwhile [ \"$1\" != -archivePath ]; do shift; done\n"
        f'mkdir -p "$2/Products/Applications"\nditto "{bundle}" "$2/Products/Applications/VetroHost.app"\n'
    )
    (tools / "codesign").write_text(
        "#!/usr/bin/env python3\n"
        "import shutil, subprocess, sys\n"
        "words = sys.argv[1:]\n"
        "real = ['/usr/bin/codesign']\n"
        "if '--sign' in words:\n"
        f"    open({str(tools / 'calls')!r}, 'a').write(' '.join(words) + '\\n')\n"
        "    words[words.index('--sign') + 1] = '-'\n"
        "    words.remove('--timestamp')\n"
        "elif words[1].startswith('--extract-certificates='):\n"
        f"    sys.exit(shutil.copy({str(tools / 'signer.der')!r}, words[1].partition('=')[2] + '0') and 0)\n"
        "elif words[0] == '-dv':\n"
        "    print('TeamIdentifier=2NXKTJVY86\\nTimestamp=now', file=sys.stderr, flush=True)\n"
        "sys.exit(subprocess.run(real + words).returncode)\n"
    )
    for tool in tools.iterdir():
        tool.chmod(0o755)
    out = copy / "dist"
    result = subprocess.run(
        [copy / "scripts/package-host-dmg.sh", "--output-dir", out, "--version", "1.0.1", "--build-number", "1000199", *options],
        capture_output=True, text=True, cwd=folder, env={**os.environ, "PATH": f"{tools}:{os.environ['PATH']}"},
    )
    calls = (tools / "calls").read_text().splitlines() if (tools / "calls").exists() else []
    return result, out, calls


with_rule, without_rule = archived(rule), archived("an earlier app")
with_profile = ("--provisioning-profile", good.name)
runs = {
    "good": (with_rule, release, *with_profile),
    "plain": (without_rule, older),
    "no-rule": (without_rule, release, *with_profile),
    "older-signer": (with_rule, older, *with_profile),
}
with ThreadPoolExecutor(max_workers=4) as pool:
    finished = {name: pool.submit(package_run, name, *arguments, folder=work) for name, arguments in runs.items()}
results = {name: future.result() for name, future in finished.items()}

result, out, calls = results["good"]
assert result.returncode == 0, result.stderr
assert run(good, "--signed-app", out / "VetroHost.app", signer=release).returncode == 0
assert (out / "VetroHost-1.0.1.dmg").is_file()
claiming = [index for index, call in enumerate(calls) if "--entitlements" in call]
signed_apps = [index for index, call in enumerate(calls) if call.endswith("/VetroHost.app")]
assert claiming == signed_apps == [len(calls) - 2] and calls[-1].endswith(".dmg"), calls

result, out, calls = results["plain"]
assert result.returncode == 0 and not any("--entitlements" in call for call in calls), (result.stderr, calls)
assert not (out / "VetroHost.app/Contents/embedded.provisionprofile").exists()

for name, reason in [("no-rule", "loses each Pairing"), ("older-signer", "did not sign the app")]:
    result, out, _ = results[name]
    assert result.returncode != 0 and reason in result.stderr, (name, result.returncode, result.stderr)
    assert list(out.iterdir()) == [], name
print(f"{len(bad)} bad profiles refused. The signature, the Keychain rule and the start check hold.")
PY

RUBY_BIN="/usr/bin/ruby"
if [ ! -x "$RUBY_BIN" ]; then
  RUBY_BIN="ruby"
fi
"$RUBY_BIN" -ryaml -e '
  build, release, project = ARGV.take(3).map { |path| YAML.safe_load(File.read(path), aliases: true) }
  steps_of = ->(doc) { doc["jobs"].values.flat_map { |job| job["steps"] } }
  runs = ->(steps) { steps.map { |step| step["run"].to_s } }
  index = ->(steps, text) { steps.index { |step| step["run"].to_s.include?(text) } }

  raise "the build with a profile must only read" unless build["permissions"] == { "contents" => "read" }
  raise "a job must not get more permissions" if build["jobs"].values.any? { |job| job["permissions"] }
  build_steps, release_steps = steps_of.(build), steps_of.(release)
  published = build_steps.map { |step| step["uses"].to_s } + runs.(build_steps)
  words = ["gh release", "actions/attest", "publish-host-appcast", "homebrew-tap", "git push", "GITHUB_TOKEN"]
  raise "the build with a profile must publish nothing" if published.any? { |text| words.any? { |word| text.include?(word) } }

  package, launch = index.(build_steps, "--provisioning-profile"), index.(build_steps, "check-host-launch.sh")
  raise "the build must start the app after packaging" unless package && launch && package < launch

  raise "a release must hold no profile yet" if index.(release_steps, "provisioning-profile")
  package, launch = index.(release_steps, "package-host-dmg.sh"), index.(release_steps, "check-host-launch.sh")
  publish = index.(release_steps, "gh release create")
  raise "a release must start the app before publication" unless package && launch && package < launch && launch < publish

  hosts = project["targets"].fetch_values("VetroHost", "VetroKeeper")
  shared = [project["settings"], *project["configFiles"].values.map { |path| File.read(File.join(ARGV[3], path)) }]
  claims = hosts.any? { |target| target.key?("entitlements") } || (hosts.map { |target| target["settings"] } + shared).to_s.include?("CODE_SIGN_ENTITLEMENTS")
  raise "Xcode must give the Host no entitlement" if claims

  build_steps.each do |step|
    next unless step["run"]
    IO.popen(["bash", "-n"], "w") { |io| io.write(step["run"]) }
    raise "bash syntax error in step #{step["name"]}" unless $?.success?
  end
' "$REPO_ROOT/.github/workflows/build-host-dmg.yml" "$REPO_ROOT/.github/workflows/release-host-dmg.yml" "$REPO_ROOT/project.yml" "$REPO_ROOT"
echo "The build with a profile publishes nothing. A release starts its app first. Xcode gives the Host no entitlement."
