# B19/S1 App Rename to Vetro and Vetro for Mac Contract

This document records the facts of B19/S1 (`#81`), each with its file.
It maps the acceptance criteria of B19/S1 to automated controls and the Host release model.
The plan in `docs/plans/vetro-v1/B19.md` records the decisions of this change.

## App display names and user-visible copy

- `VetroClient` keeps `CFBundleDisplayName` set to "Vetro" in `project.yml` and `apps/ClientApple/Info.plist`.
- `VetroHost` sets `CFBundleDisplayName` to "Vetro for Mac" and updates `NSLocalNetworkUsageDescription` in `project.yml` and `apps/HostMac/Info.plist`.
- Host menu bar, settings window, General pane, sign-in approval panel, forced view-only banner, and default host names use "Vetro for Mac" (`apps/HostMac/VetroHostApp.swift`, `apps/HostMac/UI/HostMenuBarView.swift`, `apps/HostMac/UI/Settings/GeneralPane.swift`, `apps/HostMac/UI/SignInApprovalPanel.swift`, `apps/HostMac/State/HostSessionController.swift`, `apps/HostMac/State/HostSessionController+InputPolicy.swift`, `Sources/NetworkAdapters/HostQuicServer.swift`).
- Client pairing instructions, LAN-only tailnet summary, protected-app care copy, and default client peer names use "Vetro for Mac" and "Vetro" (`apps/ClientApple/UI/PairingSheetView.swift`, `apps/ClientApple/State/TailnetReachSummary.swift`, `apps/ClientApple/State/WorkspaceStore+Care.swift`, `Sources/NetworkAdapters/ClientQuicTransport.swift`, `Sources/NetworkAdapters/ClientDualWebSocketTransport.swift`).
- `README.md`, `docs/reference/b10-s2-remote-setup-contract.md`, and `docs/reference/b14-s2-care-contract.md` name the apps "Vetro" and "Vetro for Mac".
- `apps/website/src/lib/copy-contract.test.tsx` bans "Vetro Client" and "Vetro Host" across website source files.

## Release packaging titles and unchanged technical identifiers

- `scripts/package-host-dmg.sh` creates the DMG with volume name "Vetro for Mac" and the app file `Vetro for Mac.app`. The build product `VetroHost.app` and the download name `VetroHost-${VERSION}.dmg` stay.
- `scripts/generate-host-appcast.sh` sets the RSS channel title to "Vetro for Mac Updates" and updates the channel description.
- `scripts/generate-homebrew-cask.sh` sets `name "Vetro for Mac"` and `desc "End-to-end encrypted host for Vetro remote control"`, with zero platform words in `desc`.
- `.github/workflows/release-host-dmg.yml` titles versioned releases "Vetro for Mac $TAG" and publishes `dist/appcast.xml` to `refs/heads/sparkle-appcast`.
- Bundle IDs, Xcode targets, schemes, module names, keychain services, and defaults domains stay unchanged.
- An installed `VetroHost.app` of an earlier version keeps its file name after an update. Sparkle finds the new app by its display name and writes to the old place. The setup of the Mac thus looks for both names (`HostAppFolders.appNames`).
- URL schemes, Homebrew cask tokens, download URLs, release asset names, and internal `CONTEXT.md` terms `Host` and `Client` stay unchanged.

## Acceptance criteria

- Client `CFBundleDisplayName` is "Vetro", and Host `CFBundleDisplayName` is "Vetro for Mac" [criterion:RENAME-UI-1].
- DMG volume name, appcast title, release workflow titles, and Homebrew cask `name` and `desc` use the new names. The app file is `Vetro for Mac.app`. The cask `desc` contains zero platform words, while cask tokens and download URLs stay unchanged [criterion:RENAME-PKG-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| RENAME-UI-1 | `client-testflight-metadata` | `apps/ClientAppleTests/VetroClientSmokeTests.swift` | "VetroClient TestFlight icon, orientations, and compliance" |
| RENAME-UI-1 | `host-release-metadata` | `apps/HostMacTests/VetroHostSmokeTests.swift` | "VetroHost bundle includes macOS release icon and menu-bar metadata" |
| RENAME-PKG-1 | `host-packaging-app-names` | `scripts/verify-host-dmg-packaging.sh` | "DMG volume name, display name, appcast title, Homebrew cask name and desc, and workflow titles" |
| RENAME-PKG-1 | `host-update-renamed-app` | `apps/HostMacTests/HostRemoteUpdateSignatureTests.swift` | "An installed app with the older file name accepts an update with the new one" |

## Formal model

- `formal/HostReleaseSafety.tla` and `formal/HostReleaseSafety.cfg` verify Host release signing, notarization, SLSA attestation, multi-channel appcast preservation, and Sparkle configuration safety.
- The manifest negative control drops `~inTests` from `ConfigureHostUpdater`, which violates `UpdaterStartsOnlyWhenConfigured`.
