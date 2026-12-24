#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TLC_JAR="${ASTACK_TLC_JAR:-$HOME/.cache/astack/tla2tools/1.7.4/tla2tools.jar}"

if [[ ! -f "$TLC_JAR" ]]; then
  echo "error: tla2tools.jar not found at $TLC_JAR" >&2
  exit 1
fi

python3 - "$ROOT_DIR/formal" "$TLC_JAR" <<'PY'
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re, subprocess, sys, tempfile

formal, jar = Path(sys.argv[1]), sys.argv[2]
FAILURE = "Invariant SessionNeedsPlan is violated."
FAULTS = [
    ("TailscaleTransportSafety", "dial-asks-no-plan",
     '    /\\ handshakePhase = "idle"\n    /\\ hasPlan\n',
     '    /\\ handshakePhase = "idle"\n'),
    ("TailscaleTransportSafety", "end-keeps-the-session",
     "    /\\ hasPlan' = FALSE\n    /\\ activeSessionRoute' = \"none\"\n",
     "    /\\ hasPlan' = FALSE\n    /\\ UNCHANGED activeSessionRoute\n"),
    ("TransportFailoverSafety", "reconnect-asks-no-plan",
     '    /\\ probeState[r] = "idle"\n    /\\ hasPlan\n',
     '    /\\ probeState[r] = "idle"\n'),
    ("TransportFailoverSafety", "end-keeps-the-probes",
     "    /\\ hasPlan' = FALSE\n    /\\ probeState' = [r \\in Routes |-> \"cancelled\"]\n",
     "    /\\ hasPlan' = FALSE\n    /\\ UNCHANGED probeState\n"),
]


def check(model, fault=None):
    source = (formal / f"{model}.tla").read_text()
    if fault:
        name, before, after = fault
        if source.count(before) != 1:
            return False, f"{model} {name}: the text to change occurs {source.count(before)} times"
        source = source.replace(before, after)
    with tempfile.TemporaryDirectory(prefix="vetro-plan-tla-") as folder:
        Path(folder, f"{model}.tla").write_text(source)
        Path(folder, f"{model}.cfg").write_text((formal / f"{model}.cfg").read_text())
        run = subprocess.run(
            ["java", "-cp", jar, "tlc2.TLC", "-workers", "1", "-seed", "1", "-deadlock",
             "-config", f"{model}.cfg", f"{model}.tla"],
            cwd=folder, capture_output=True, text=True, check=False,
        )
    if fault:
        return run.returncode != 0 and FAILURE in run.stdout, f"{model} fails with {fault[0]}"
    counts = re.findall(r"([\d,]+) distinct states found, 0 states left", run.stdout)
    return run.returncode == 0 and bool(counts), f"{model} holds in {counts[-1] if counts else 0} states"


jobs = [(model, None) for model in dict.fromkeys(fault[0] for fault in FAULTS)]
jobs += [(model, tuple(fault)) for model, *fault in FAULTS]
with ThreadPoolExecutor(max_workers=2) as pool:
    results = list(pool.map(lambda job: check(*job), jobs))
for passed, line in results:
    print("PASS" if passed else "FAIL", line)
sys.exit(0 if all(passed for passed, _ in results) else 1)
PY
