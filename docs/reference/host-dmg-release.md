# VetroHost macOS DMG Release Contract

This contract defines Developer ID signing, notarization, and GitHub Releases for `VetroHost` (`uk.co.comonad.vetro.host`).

## Requirements

- [criterion:REL-HOST-1] `VetroHost` `Release` enables Hardened Runtime and `Developer ID Application` with team `2NXKTJVY86` and `--timestamp`. It bundles `AppIcon`, creates a verifiable `.dmg` with an `Applications` link, and writes a SHA-256 checksum.

## Local Signed Install and Release

1. Run `./scripts/package-host-dmg.sh --output-dir dist` on a Mac with `Developer ID Application: Comonad Limited (2NXKTJVY86)`.
2. Copy `dist/VetroHost.app` into `/Applications` and launch `VetroHost`.
3. Grant Screen Recording, Accessibility, and Local Network access in macOS System Settings.

## Automated GitHub Releases

Add these repository secrets in GitHub before you push a `v*` tag or run `.github/workflows/release-host-dmg.yml`:

- `DEVELOPER_ID_CERTIFICATE_BASE64`: base64 text of the `.p12` certificate for `Developer ID Application`.
- `DEVELOPER_ID_CERTIFICATE_PASSWORD`: password for the `.p12` certificate.
- `APPLE_NOTARY_KEY_BASE64`: base64 text of the `.p8` key for App Store Connect.
- `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID`: key ID and issuer ID for App Store Connect.
