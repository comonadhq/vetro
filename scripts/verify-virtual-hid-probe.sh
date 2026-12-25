#!/bin/sh
# [control:hid-probe-no-profile] [control:hid-probe-rules] [control:hid-probe-leaves-nothing]
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/vetro-hid-verify.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
SOURCES="$REPO_ROOT/scripts/virtual-hid-probe"

swiftc -parse-as-library -swift-version 6 -warnings-as-errors \
  "$SOURCES/ProbePlan.swift" "$SOURCES/ProbeRunner.swift" "$SOURCES/SecondProcess.swift" "$SOURCES/check/"*.swift -o "$WORK/check"
"$WORK/check" "$REPO_ROOT/docs/reference/b18-s3-virtual-hid-probe.md"

PYTHONDONTWRITEBYTECODE=1 python3 - "$REPO_ROOT" "$WORK" <<'PY'
import datetime
import hashlib
import os
import plistlib
import signal
import subprocess
import sys
import time
from pathlib import Path

root, work = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(root / "scripts"))
from signing_fixture import certificate, codesign_tool, signed_profile, tool

probe = root / "scripts/probe-virtual-hid.sh"
declared = plistlib.loads((root / "scripts/virtual-hid-probe/VirtualHidProbe.entitlements").read_bytes())
assert declared == {
    "com.apple.application-identifier": "2NXKTJVY86.uk.co.comonad.vetro.hid-probe",
    "com.apple.developer.team-identifier": "2NXKTJVY86",
    "com.apple.developer.hid.virtual.device": True,
}, declared
key, pem, signer = certificate(work, "development")
sha1 = hashlib.sha1(signer).hexdigest()


def profile(name, **changes):
    in_a_year = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) + datetime.timedelta(days=365)
    document = {
        "Entitlements": declared,
        "ProvisionedDevices": ["THIS-MAC"],
        "ExpirationDate": in_a_year,
        "DeveloperCertificates": [signer],
        **changes,
    }
    return signed_profile(work, name, key, pem, document)


def start(name, *arguments, open_text="exit 0", delays=("immediate", "immediate"), identities=()):
    tools = work / f"tools-{name}"
    codesign_tool(tools, signer)
    log = tools / "log"
    listed = "".join(f'  {number}) {found.upper()} "Apple Development: Test"\\n' for number, found in enumerate(identities, 1))
    tool(tools, "security", f"#!/bin/sh\n[ \"$*\" = 'find-identity -v -p codesigning' ] && printf '{listed}'\n")
    tool(tools, "system_profiler", "#!/bin/sh\necho '      Provisioning UDID: THIS-MAC'\n")
    tool(tools, "tccutil", f'#!/bin/sh\necho "tccutil $*" >> "{log}"\nkill -HUP $PPID\nsleep 0.2\n')
    tool(tools, "open", f'#!/bin/sh\necho "open $*" >> "{log}"\nAPP="$3"\nREPORT="$6"\n{open_text}\n')
    if name != "whole":
        tool(tools, "swiftc", '#!/bin/sh\nfor PRODUCT in "$@"; do :; done\ncp /usr/bin/true "$PRODUCT"\n')
    (tools / "delays").write_text("\n".join(delays) + "\n")
    tool(tools, "sysadminctl", f"""#!/bin/sh
echo "2026-12-25 sysadminctl[1:2] screenLock delay is $(head -n 1 "{tools}/delays")" >&2
sed -i '' 1d "{tools}/delays"
""")
    folder = work / f"tmp-{name}"
    folder.mkdir()
    (work / f"cwd-{name}").mkdir()
    environment = {**os.environ, "PATH": f"{tools}:{os.environ['PATH']}", "TMPDIR": str(folder)}
    process = subprocess.Popen(
        [probe, *map(str, arguments)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=environment,
        cwd=work / f"cwd-{name}", preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL),
    )
    return process, folder, log


def kept_reports(name):
    return [file.read_text() for file in (work / f"cwd-{name}").glob("virtual-hid-report-*.md")]


def run(name, *arguments, **settings):
    process, folder, log = start(name, *arguments, **settings)
    out, error = process.communicate()
    lines = log.read_text().splitlines() if log.exists() else []
    return process.returncode, out, error, lines, list(folder.iterdir())


good = profile("good")
signed = ("--profile", good, "--identity", sha1)
refused = {
    "none": ((), 3, "Missing: the development profile for 2NXKTJVY86.uk.co.comonad.vetro.hid-probe"),
    "none-names-this-mac": ((), 3, "The ID of this Mac is THIS-MAC"),
    "run-only": (("--run",), 3, "The probe made no device"),
    "unknown": (("--lock",), 2, "Unknown argument"),
    "identity": (("--profile", good, "--identity", "Apple Development"), 2, "SHA-1 of a certificate"),
    "gamepad": ((*signed, "--gamepad-id", "pad"), 2, "two hexadecimal numbers with 0x"),
    "gamepad-decimal": ((*signed, "--gamepad-id", "1118:736"), 2, "two hexadecimal numbers with 0x"),
    "other-mac": (
        ("--profile", profile("other-mac", ProvisionedDevices=["OTHER"]), "--identity", sha1, "--run"),
        1, "The ID of this Mac is THIS-MAC",
    ),
    "other-app": (
        ("--profile", profile("other-app", Entitlements={**declared, "com.apple.application-identifier": "2NXKTJVY86.uk.co.comonad.vetro.host"}), "--identity", sha1, "--run"),
        1, "is not for 2NXKTJVY86.uk.co.comonad.vetro.hid-probe",
    ),
}
for name, (arguments, status, reason) in refused.items():
    code, _, error, lines, left = run(name, *arguments)
    assert code == status and reason in error and lines == [] and left == [], (name, code, error, lines, left)
code, out, error, lines, left = run("read-only", *signed)
assert code == 0 and "It made no device" in out and lines == [] and left == [], (code, out, error, lines, left)
code, out, error, lines, left = run("finds-identity", "--profile", good, identities=("a" * 40, sha1))
assert code == 0 and f"--identity {sha1} --run" in out and lines == [] and left == [], (code, out, error)
code, out, error, lines, left = run("other-identity", "--profile", good, identities=("a" * 40,))
assert code == 1 and "The profile lists no certificate of this Mac that you can use" in error, (code, error)
assert "The ID of this Mac" not in error, error
no_hid = {key: value for key, value in declared.items() if "hid" not in key}
code, out, error, lines, left = run("no-hid", "--profile", profile("no-hid", Entitlements=no_hid), "--identity", sha1)
assert code == 1 and "select HID Virtual Device (development) in the App ID" in error, (code, error)
code, out, error, lines, left = run("no-identity", "--profile", good)
assert code == 1 and "This Mac has no certificate for signing" in error, (code, error)
code, out, error, lines, left = run("read-only-again", *signed)
next_start = f'scripts/probe-virtual-hid.sh --profile "{good}" --identity {sha1} --run'
assert next_start in out, out

system_file = work / "gamepads.plist"
system_file.write_bytes(plistlib.dumps({"IOKitPersonalities": {
    "not-virtual": {"VendorID": 1, "ProductID": 1},
    "second": {"GCIOMatchVirtual": True, "VendorID": 1118, "ProductIDArray": [736, 733]},
    "third": {"GCIOMatchVirtual": True, "VendorID": 1356, "ProductID": 5},
}}))
first_id = [root / "scripts/virtual-hid-probe/first_gamepad_id.py"]
for file, wanted in ((system_file, "0x045e:0x02dd\n"), (work / "no-file", "")):
    assert subprocess.run([*first_id, file], check=True, capture_output=True, text=True).stdout == wanted

app = work / "kept.app"
kept = f'ditto "$APP" "{app}"\necho "the report" > "$REPORT"'
slow = f'''for name in app second-process; do
  /bin/bash -c 'exec -a "$0" sleep 120' "$APP/Contents/MacOS/$name" >/dev/null 2>&1 &
  echo $! >> pids
done
echo "the report of a stopped run" > "$REPORT"
touch ready
wait'''
reset = "tccutil reset All uk.co.comonad.vetro.hid-probe"
code, out, error, lines, left = run("whole", *signed, "--run", "--gamepad-id", "0x4d:0x5", open_text=kept)
assert code == 0 and "the report\n" in out, (code, out, error)
same = "the report\n- The password delay of the Lock Screen was `immediate` before the run and `immediate` after it.\n"
assert kept_reports("whole") == [same] and "Set the password delay" not in out, (kept_reports("whole"), out)

assert lines[0].startswith("open -n -W ") and lines[0].endswith("--gamepad-id 0x4d:0x5"), lines
assert lines[1:] == [reset] and left == [], (lines, left)

code, out, error, lines, left = run(
    "changed", *signed, "--run", open_text='echo "the report" > "$REPORT"', delays=("immediate", "300 seconds")
)
reminder = """Set the password delay of the Lock Screen back to: immediate
Open System Settings, Lock Screen, and change the time before macOS asks for the password.
"""
changed = same.replace("`immediate` after", "`300 seconds` after") + reminder
assert code == 0 and kept_reports("changed") == [changed], (code, kept_reports("changed"), error)
assert "The password delay of the Lock Screen is now: immediate" in out, out
assert "Set the password delay of the Lock Screen back to: immediate" in out, out
code, out, error, lines, left = run("no-report", *signed, "--run")
assert code == 1 and "so there is no report" in error and kept_reports("no-report") == [], (code, out, error)
code, out, error, lines, left = run("refused-start", *signed, "--run", open_text="exit 1")
assert code == 1 and "macOS did not start the probe app, so there is no report" in error, (code, out, error)
code, out, error, lines, left = run("no-report-changed", *signed, "--run", delays=("immediate", "300 seconds"))
assert reminder in out and kept_reports("no-report-changed") == [], (code, out, error)

stops = {"control-c": (signal.SIGINT, 130), "stopped": (signal.SIGTERM, 143)}
started = {name: start(name, *signed, "--run", open_text=slow, delays=("immediate", "300 seconds")) for name in stops}
for name, (process, folder, log) in started.items():
    ready = work / f"cwd-{name}" / "ready"
    deadline = time.monotonic() + 600
    while not ready.exists() and process.poll() is None and time.monotonic() < deadline:
        time.sleep(0.1)
    assert ready.exists(), "the run did not start its app"
    process.send_signal(stops[name][0])
    out, _ = process.communicate(timeout=60)
    assert process.returncode == stops[name][1] and list(folder.iterdir()) == [], (process.returncode, folder)
    assert kept_reports(name) == [changed.replace("the report\n", "the report of a stopped run\n")], kept_reports(name)
    assert "the report of a stopped run" in out and "Set the password delay of the Lock Screen back" in out, out
    assert log.read_text().splitlines()[1:] == [reset]
    for pid in (work / f"cwd-{name}" / "pids").read_text().split():
        state = subprocess.run(["ps", "-o", "state=", "-p", pid], capture_output=True, text=True).stdout.strip()
        assert state in ("", "Z"), f"the process {pid} still runs"

assert (app / "Contents/embedded.provisionprofile").read_bytes() == good.read_bytes()
symbols = subprocess.run(["nm", "-u", app / "Contents/MacOS/VirtualHidProbe"], check=True, capture_output=True, text=True).stdout
assert "HIDVirtualDevice" in symbols, "the app has no virtual device"
for word in ("SecItem", "SecKeychain", "SecKey", "LAContext", "CGDisplayCapture", "SACLockScreen"):
    assert word not in symbols, word
print(f"{len(refused)} wrong starts refused. The app has no Keychain call, and the script leaves nothing.")
PY
