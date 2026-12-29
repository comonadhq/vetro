#!/usr/bin/env python3
from __future__ import annotations

import argparse
import datetime
import hashlib
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

TEAM = "2NXKTJVY86"
APP_ID = f"{TEAM}.uk.co.comonad.vetro.host"
HID_KEY = "com.apple.developer.hid.virtual.device"
RELEASE_CERTIFICATE_SHA1 = "f27b44d5ae32ff2d83af54447e74ae5b985bd61f"
KEYCHAIN_RULE_TEXT = b"A newer version moved the record to the Data Protection Keychain"


class ProfileError(Exception):
    pass


def read_profile(path: Path) -> dict:
    decoded = subprocess.run(
        ["/usr/bin/openssl", "smime", "-verify", "-noverify", "-inform", "DER", "-in", str(path)],
        capture_output=True,
    )
    if decoded.returncode != 0:
        raise ProfileError("the profile is not a signed profile")
    try:
        return plistlib.loads(decoded.stdout)
    except plistlib.InvalidFileException as error:
        raise ProfileError("the profile holds no property list") from error


def certificate_words(sha1: str) -> str:
    if sha1 == RELEASE_CERTIFICATE_SHA1:
        return "the release certificate that expires on 1 January 2028"
    return f"the certificate {sha1}"


def check_devices(profile: dict, device: str | None) -> None:
    if device is None and profile.get("ProvisionsAllDevices") is not True:
        raise ProfileError("the profile is not for all devices")
    if device is not None and device not in profile.get("ProvisionedDevices", []):
        raise ProfileError("the profile does not list this Mac")


def check_profile(profile: dict, now: datetime.datetime, app_id: str, device: str | None, certificate_sha1: str) -> None:
    entitlements = profile.get("Entitlements", {})
    if entitlements.get("com.apple.application-identifier") != app_id:
        raise ProfileError(f"the profile is not for {app_id}")
    if entitlements.get("com.apple.developer.team-identifier") != TEAM:
        raise ProfileError(f"the profile is not for the team {TEAM}")
    if entitlements.get(HID_KEY) is not True:
        raise ProfileError(f"the profile does not permit {HID_KEY}")
    check_devices(profile, device)
    if profile["ExpirationDate"] <= now:
        raise ProfileError("the profile is past its expiry date")
    listed = {hashlib.sha1(der).hexdigest() for der in profile.get("DeveloperCertificates", [])}
    if certificate_sha1 not in listed:
        raise ProfileError(f"the profile does not list {certificate_words(certificate_sha1)}")


def check_entitlements(entitlements: dict, profile: dict) -> None:
    permitted = profile["Entitlements"]
    for key, value in entitlements.items():
        if key == "com.apple.security.device.audio-input" and value is True and key not in permitted:
            continue
        if key == "com.apple.developer.icloud-services" and value == ["CloudKit"] and permitted.get(key) == "*":
            continue
        if permitted.get(key) != value:
            raise ProfileError(f"the profile does not permit the value of {key}")


def check_app(app: Path) -> None:
    executable = app / "Contents" / "MacOS" / "VetroHost"
    if KEYCHAIN_RULE_TEXT not in executable.read_bytes():
        raise ProfileError("this app chooses its Keychain from its entitlements, so a profile loses each Pairing")


def signer_sha1(app: Path) -> str | None:
    with tempfile.TemporaryDirectory() as folder:
        prefix = Path(folder) / "certificate"
        subprocess.run(["codesign", "-d", f"--extract-certificates={prefix}", str(app)], capture_output=True)
        leaf = Path(f"{prefix}0")
        return hashlib.sha1(leaf.read_bytes()).hexdigest() if leaf.is_file() else None


def check_signature(app: Path, entitlements: dict, profile_path: Path, certificate_sha1: str) -> None:
    embedded = app / "Contents" / "embedded.provisionprofile"
    if not embedded.is_file() or embedded.read_bytes() != profile_path.read_bytes():
        raise ProfileError("the app does not hold the profile")
    signed = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(app)], capture_output=True)
    if signed.returncode != 0 or plistlib.loads(signed.stdout or plistlib.dumps({})) != entitlements:
        raise ProfileError("the signature does not hold exactly the requested entitlements")
    if signer_sha1(app) != certificate_sha1:
        raise ProfileError(f"{certificate_words(certificate_sha1)} did not sign the app")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--profile", type=Path, required=True)
    parser.add_argument("--entitlements", type=Path, required=True)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--signed-app", type=Path)
    parser.add_argument("--app-id", default=APP_ID)
    parser.add_argument("--device")
    parser.add_argument("--certificate-sha1", default=RELEASE_CERTIFICATE_SHA1)
    arguments = parser.parse_args()
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    try:
        profile = read_profile(arguments.profile)
        check_profile(profile, now, arguments.app_id, arguments.device, arguments.certificate_sha1)
        entitlements = plistlib.loads(arguments.entitlements.read_bytes())
        check_entitlements(entitlements, profile)
        if arguments.app:
            check_app(arguments.app)
        if arguments.signed_app:
            check_signature(arguments.signed_app, entitlements, arguments.profile, arguments.certificate_sha1)
    except ProfileError as error:
        print(f"Refused the profile: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
