#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TLC_JAR="${ASTACK_TLC_JAR:-$HOME/.cache/astack/tla2tools/1.7.4/tla2tools.jar}"

if [[ ! -f "$TLC_JAR" ]]; then
  echo "error: tla2tools.jar not found at $TLC_JAR" >&2
  exit 1
fi

python3 - "$ROOT_DIR" "$TLC_JAR" <<'PY'
import os
import shutil
import subprocess
import sys
import tempfile

root_dir, tlc_jar = sys.argv[1], sys.argv[2]
tla_path = os.path.join(root_dir, "formal", "HostCareSafety.tla")
cfg_path = os.path.join(root_dir, "formal", "HostCareSafety.cfg")

with open(tla_path, "r", encoding="utf-8") as fh:
    source = fh.read()
with open(cfg_path, "r", encoding="utf-8") as fh:
    config = fh.read()


def run_tlc(label, content):
    tmpdir = tempfile.mkdtemp(prefix=f"vetro-care-tla-{label}-")
    try:
        with open(os.path.join(tmpdir, "HostCareSafety.tla"), "w", encoding="utf-8") as fh:
            fh.write(content)
        with open(os.path.join(tmpdir, "HostCareSafety.cfg"), "w", encoding="utf-8") as fh:
            fh.write(config)
        proc = subprocess.run(
            [
                "java",
                "-cp",
                tlc_jar,
                "tlc2.TLC",
                "-workers",
                "1",
                "-seed",
                "1",
                "-deadlock",
                "-config",
                "HostCareSafety.cfg",
                "HostCareSafety.tla",
            ],
            cwd=tmpdir,
            capture_output=True,
            text=True,
            check=False,
        )
        return proc.returncode, proc.stdout + "\n" + proc.stderr
    finally:
        shutil.rmtree(tmpdir)


code, output = run_tlc("positive", source)
if code != 0 or "Model checking completed. No error has been found." not in output:
    print("FAIL: positive HostCareSafety check failed", file=sys.stderr)
    print(output, file=sys.stderr)
    sys.exit(1)
print("PASS positive HostCareSafety")

cases = [
    (
        "commit-ignores-policy",
        "    /\\ removed' = removed \\cup (inFlightEntries \\cap policyValid)\n",
        "    /\\ removed' = removed \\cup inFlightEntries\n",
        "Invariant ConfirmRemovesOnlyNewestPreview is violated.",
    ),
    (
        "commit-removes-older-preview",
        "    /\\ removed' = removed \\cup (inFlightEntries \\cap policyValid)\n",
        "    /\\ removed' = removed \\cup olderPreviewEntries\n",
        "Invariant ConfirmRemovesOnlyNewestPreview is violated.",
    ),
    (
        "commit-bypasses-revocation",
        (
            "CommitInFlightConfirm ==\n"
            "    /\\ inFlightConfirm\n"
            "    /\\ activeSession # 0\n"
            "    /\\ activeSession = inFlightSession\n"
            "    /\\ negotiated\n"
            "    /\\ inputEnabled\n"
            "    /\\ confirmGeneration = inFlightGeneration\n"
            "    /\\ ~inFlightRevoked\n"
        ),
        (
            "CommitInFlightConfirm ==\n"
            "    /\\ inFlightConfirm\n"
            "    /\\ activeSession # 0\n"
            "    /\\ activeSession = inFlightSession\n"
            "    /\\ negotiated\n"
            "    /\\ inputEnabled\n"
        ),
        "Invariant ConfirmRemovesOnlyNewestPreview is violated.",
    ),
    (
        "stale-confirm-removes-older",
        (
            "ConfirmStalePreview(pid) ==\n"
            "    /\\ activeSession # 0\n"
            "    /\\ negotiated\n"
            "    /\\ inputEnabled\n"
            "    /\\ pid \\in PreviewIds\n"
            "    /\\ (latestPreviewId = 0 \\/ pid # latestPreviewId \\/ latestPreviewSession # activeSession)\n"
            "    /\\ auditCount < MaxAudit\n"
            "    /\\ lastOp' = \"confirm_stale\"\n"
            "    /\\ auditCount' = auditCount + 1\n"
            "    /\\ UNCHANGED <<\n"
            "        activeSession, negotiated, inputEnabled, confirmGeneration,\n"
            "        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,\n"
            "        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,\n"
            "        policyValid, removed\n"
            "       >>\n"
        ),
        (
            "ConfirmStalePreview(pid) ==\n"
            "    /\\ activeSession # 0\n"
            "    /\\ negotiated\n"
            "    /\\ inputEnabled\n"
            "    /\\ pid \\in PreviewIds\n"
            "    /\\ (latestPreviewId = 0 \\/ pid # latestPreviewId \\/ latestPreviewSession # activeSession)\n"
            "    /\\ auditCount < MaxAudit\n"
            "    /\\ removed' = removed \\cup olderPreviewEntries\n"
            "    /\\ lastOp' = \"confirm_stale\"\n"
            "    /\\ auditCount' = auditCount + 1\n"
            "    /\\ UNCHANGED <<\n"
            "        activeSession, negotiated, inputEnabled, confirmGeneration,\n"
            "        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,\n"
            "        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,\n"
            "        policyValid\n"
            "       >>\n"
        ),
        "Invariant ConfirmRemovesOnlyNewestPreview is violated.",
    ),
    (
        "view-only-refusal-removes-entry",
        (
            "RefuseViewOnlyCare ==\n"
            "    /\\ activeSession # 0\n"
            "    /\\ negotiated\n"
            "    /\\ ~inputEnabled\n"
            "    /\\ auditCount < MaxAudit\n"
            "    /\\ lastOp' = \"refused_view_only\"\n"
            "    /\\ auditCount' = auditCount + 1\n"
            "    /\\ UNCHANGED <<\n"
            "        activeSession, negotiated, inputEnabled, confirmGeneration,\n"
            "        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,\n"
            "        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,\n"
            "        policyValid, removed\n"
            "       >>\n"
        ),
        (
            "RefuseViewOnlyCare ==\n"
            "    /\\ activeSession # 0\n"
            "    /\\ negotiated\n"
            "    /\\ ~inputEnabled\n"
            "    /\\ auditCount < MaxAudit\n"
            "    /\\ removed' = removed \\cup {\"e1\"}\n"
            "    /\\ lastOp' = \"refused_view_only\"\n"
            "    /\\ auditCount' = auditCount + 1\n"
            "    /\\ UNCHANGED <<\n"
            "        activeSession, negotiated, inputEnabled, confirmGeneration,\n"
            "        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,\n"
            "        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,\n"
            "        policyValid\n"
            "       >>\n"
        ),
        "Invariant ConfirmRemovesOnlyNewestPreview is violated.",
    ),
]

for name, original, replacement, expected in cases:
    if source.count(original) != 1:
        print(f"FAIL: pattern count for {name} is {source.count(original)}, expected 1", file=sys.stderr)
        sys.exit(1)
    mut_code, mut_out = run_tlc(name, source.replace(original, replacement, 1))
    if mut_code == 0 or expected not in mut_out:
        print(f"FAIL: negative control {name} did not produce expected violation: {expected}", file=sys.stderr)
        print(mut_out, file=sys.stderr)
        sys.exit(1)
    print(f"PASS negative {name}")

print(f"OK: positive + {len(cases)} negative controls verified")
PY
