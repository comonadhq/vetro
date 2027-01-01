# B18/S1 LAN Wake-on-LAN Contract

This document records the facts of `B18/S1` (`#103`), each with its file.
It maps the acceptance criteria of `B18/S1` to automated controls and the TLA+ safety model.
The plan in `docs/plans/vetro-v1/B18.md` records the decisions of this change.

## Protocol, pairing, and Host MAC sharing

- `docs/adr/0011-protocol-versions-for-v1-features.md` amends protocol version `11` with `ProtocolFeatureSet.wakeOnLAN` (`1 << 11`) and `ControlMessage.hostWakeInfo` (tag `45`).
- `Sources/CoreProtocol/WakeOnLAN.swift` defines `MACAddress`, `HostWakeInfo`, and `WakeOnLANPacket`.
- `MACAddress` accepts 6-byte unicast Ethernet addresses and rejects all-zero, broadcast, and multicast addresses.
- `WakeOnLANPacket.buildMagicPacket(for:)` outputs a 102-byte IEEE 802.3 magic packet with six `0xFF` bytes followed by sixteen MAC copies.
- `Sources/CoreProtocol/ControlMessage+WakeCodec.swift` encodes tag `45` with 1 to 4 unique unicast MAC addresses.
- `Sources/CoreProtocol/SessionStateMachine.swift` allows `.hostWakeInfo` only from Host to Client after `.welcome` when `.wakeOnLAN` negotiates.
- `Sources/CryptoNoise/PairingPayload.swift` adds optional `mac` query parameters to `PairingPayload` v2 URIs and keeps older URIs valid.
- `Sources/VetroFuzz/WakeOnLANFuzz.swift` fuzzes `MACAddress`, `HostWakeInfo`, tag `45`, and `PairingPayload` `mac` decoding.
- `apps/HostMac/Pairing/HostNetworkAddressResolver.swift` collects active physical `en*` Ethernet MAC addresses and excludes loopback, virtual, and Tailscale adapters.
- `apps/HostMac/State/HostSessionController.swift` and `HostSessionController+Session.swift` include valid LAN MACs in pairing QR URIs and send `.hostWakeInfo` after `.welcome`.

## Client broadcaster, entitlement gate, UI, and Siri intent

- `Sources/NetworkAdapters/WakeOnLANBroadcaster.swift` computes directed IPv4 subnet broadcasts for physical broadcast-capable `en*` LAN interfaces plus `255.255.255.255` on UDP port `9`.
- `WakeOnLANBroadcastTargets` excludes loopback, link-local, Tailscale, cellular (`pdp_ip*`), VPN (`utun*`), and point-to-point adapters.
- `Sources/NetworkAdapters/WakeOnLANClient.swift` refuses blocked calls with 0 broadcasts, sends bounded magic packet bursts, and confirms Host readiness through authenticated Noise `ClientQuicTransport.probe`.
- `Config/Base.xcconfig`, `Config/SelfHosted.xcconfig`, and `project.yml` set `VETRO_MULTICAST_ENTITLEMENT_ENABLED = NO` and keep `com.apple.developer.networking.multicast` out of `VetroClient.entitlements` (`B18 D11`).
- `apps/ClientApple/Security/WakeOnLANEntitlementChecker.swift` requires `VetroMulticastEntitlementConfigured` and, when `embedded.mobileprovision` exists, a boolean `true` `com.apple.developer.networking.multicast` entry.
- `apps/ClientApple/Security/ClientKeychainStore.swift` stores `wakeMACAddresses` in Client Keychain only and writes 0 MAC bytes to App Group widget snapshots.
- `apps/ClientApple/Intents/VetroWakeCoordinator.swift` enforces device lock, Face ID lock, Keychain availability, pairing exclusion, entitlement, MAC presence, and LAN checks before broadcasts.
- `MacDetailsSections.swift` starts Wake Mac. The row is off for the Mac of the open Session. It shows only in a build with the entitlement. `FirstScreenNotices.swift` shows the progress, Cancel and the reason of a failure. In one column, the card of the Mac shows the progress and Cancel (`LobbyMacCard.swift`). `WorkspaceStore+WakeOnLAN.swift` connects after the wake.
- `scripts/check-client-localizations.sh`, `scripts/verify-client-release-archive.sh`, and `apps/ClientAppleTests/ClientReleaseComplianceTests.swift` verify all 9 languages, `ITMS-90626` compliance, and multicast flag parity.
- No build has a Wake action for the Shortcuts app or Siri. iOS reads the list of App Shortcuts at build time, so no check in the app can hide an action that always fails. The archive check refuses a build that has it. When Apple grants the entitlement, a revert of the commit "take Wake Computer out of Siri and Shortcuts" brings the action back with its 9 languages.

## Acceptance criteria

- Given a paired Host on LAN with a stored unicast MAC and entitlement, then Wake Mac sends 102-byte UDP port 9 magic packets [criterion:WOL-1].
- Given the Mac wakes within the wait window, then Noise probe reports ready, widgets show awake, and the app connects cleanly [criterion:WOL-2].
- Given a missing entitlement, then the app has no row for Wake Mac and sends 0 broadcasts. Given a missing MAC, off-LAN path, or locked Client state, then Wake Mac shows the reason and sends 0 broadcasts [criterion:WOL-3].
- Given the Mac stays asleep past timeout or the caller cancels, then the Client cancels and shows a timeout error with 0 passwords [criterion:WOL-4].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WOL-1 | `wake-on-lan-protocol` | `Tests/CoreProtocolTests/WakeOnLANProtocolTests.swift` | "ProtocolFeatureSet allocates bit 11 for wakeOnLAN inside v1Baseline" |
| WOL-1 | `pairing-wake-mac` | `Tests/CryptoNoiseTests/PairingPayloadWakeMACTests.swift` | "PairingPayload v2 preserves legacy URIs without mac and round-trips optional unicast mac addresses" |
| WOL-1 | `host-wake-mac-sharing` | `apps/HostMacTests/HostWakeOnLANTests.swift` | "HostNetworkAddressResolver ranks physical LAN en* MACs and filters virtual, down, and duplicate entries" |
| WOL-1 | `wake-on-lan-client` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` | "WakeOnLANBroadcastTargets computes subnet directed broadcasts and excludes loopback and Tailscale" |
| WOL-2 | `wake-on-lan-client` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` | "WakeOnLANBroadcastTargets computes subnet directed broadcasts and excludes loopback and Tailscale" |
| WOL-2 | `wake-on-lan-intents` | `apps/ClientAppleTests/ClientWakeOnLANTests.swift` | "PairedHostRecord decodes legacy JSON, persists QR and Session hostWakeInfo MACs in Keychain only" |
| WOL-2 | `siri-app-intents-itms-90626` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` | "App Intents and AppShortcuts metadata omit Apple trademark terms" |
| WOL-3 | `wake-on-lan-client` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` | "WakeOnLANBroadcastTargets computes subnet directed broadcasts and excludes loopback and Tailscale" |
| WOL-3 | `wake-on-lan-intents` | `apps/ClientAppleTests/ClientWakeOnLANTests.swift` | "PairedHostRecord decodes legacy JSON, persists QR and Session hostWakeInfo MACs in Keychain only" |
| WOL-3 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient and VetroWidgets Release archive verified" |
| WOL-3 | `client-localization-export` | `scripts/check-client-localizations.sh` | "VetroClient and VetroWidgets Release localizations verified" |
| WOL-4 | `wake-on-lan-client` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` | "WakeOnLANBroadcastTargets computes subnet directed broadcasts and excludes loopback and Tailscale" |
| WOL-4 | `wake-on-lan-intents` | `apps/ClientAppleTests/ClientWakeOnLANTests.swift` | "PairedHostRecord decodes legacy JSON, persists QR and Session hostWakeInfo MACs in Keychain only" |

## Formal model

- `formal/WakeOnLANSafety.tla` and `formal/WakeOnLANSafety.cfg` model locks, pairing, entitlement, stored MACs, local network, Host wake, readiness probes, and cancel paths (`MaxBroadcasts = 2`).
- TLC verifies `TypeOK` and `NoBroadcastWhenBlocked`.
- Seven negative controls in `.astack/proof/b18-s1-wake-on-lan.json` verify that each injected defect breaks `NoBroadcastWhenBlocked`.
