from __future__ import annotations

import plistlib
import subprocess
from pathlib import Path

CODESIGN = '''#!/usr/bin/env python3
import shutil, subprocess, sys
words = sys.argv[1:]
if "--sign" in words:
    open({calls!r}, "a").write(" ".join(words) + "\\n")
    words[words.index("--sign") + 1] = "-"
    words = [word for word in words if not word.startswith("--timestamp")]
elif words[1].startswith("--extract-certificates="):
    shutil.copy({signer!r}, words[1].partition("=")[2] + "0")
    sys.exit(0)
elif words[0] == "-dv":
    print("TeamIdentifier=2NXKTJVY86\\nTimestamp=now", file=sys.stderr, flush=True)
sys.exit(subprocess.run(["/usr/bin/codesign", *words]).returncode)
'''


def certificate(work: Path, name: str) -> tuple[Path, Path, bytes]:
    key, pem = work / f"{name}.key", work / f"{name}.pem"
    subprocess.run(
        ["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30",
         "-subj", "/CN=Developer ID Application: Test", "-keyout", key, "-out", pem],
        check=True, capture_output=True,
    )
    der = subprocess.run(["/usr/bin/openssl", "x509", "-in", pem, "-outform", "DER"], check=True, capture_output=True)
    return key, pem, der.stdout


def signed_profile(work: Path, name: str, key: Path, pem: Path, document: dict) -> Path:
    plain, signed = work / f"{name}.plist", work / f"{name}.provisionprofile"
    plain.write_bytes(plistlib.dumps(document))
    subprocess.run(
        ["/usr/bin/openssl", "smime", "-sign", "-nodetach", "-binary", "-signer", pem, "-inkey", key,
         "-outform", "DER", "-in", plain, "-out", signed],
        check=True, capture_output=True,
    )
    return signed


def tool(folder: Path, name: str, text: str) -> None:
    folder.mkdir(exist_ok=True)
    (folder / name).write_text(text)
    (folder / name).chmod(0o755)


def codesign_tool(folder: Path, signer: bytes) -> Path:
    folder.mkdir(exist_ok=True)
    (folder / "signer.der").write_bytes(signer)
    calls = folder / "calls"
    tool(folder, "codesign", CODESIGN.format(calls=str(calls), signer=str(folder / "signer.der")))
    return calls
