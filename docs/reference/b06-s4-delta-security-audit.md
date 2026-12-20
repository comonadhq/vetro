# B06/S4 Delta Security Audit of B08 and B18

This document records the targeted v1.0 delta security audit (`index D34`, `B06 D6`, `B06 D7`, `B06 D10`) for `B08` and `B18`.
Audited commit: `4dc70c8b` on protocol version 11 (`ControlMessage.currentProtocolVersion == 11`).
Every cited file and line range was opened and verified directly in source code.

## Executive Verdict

- **Critical findings:** 0.
- **High findings:** 5 (`#204`, `#205`, `#206`, `#207`, `#208`).
- **Medium findings:** 8 (`#209`, `#210`, `#211`, `#212`, `#213`, `#214`, `#215`, `#216`).
- **Low findings:** 9 (`#217`, `#218`, `#219`, `#220`, `#221`, `#222`, `#223`, `#224`, `#225`).
- **Clean-room status:** 0 references to external commercial origins across `Sources/`, `apps/`, `Packages/`, and `docs/`.
- **Release-gate verdict:** Close all 5 high findings (`#204` to `#208`) in separate PRs before tagging `v1.0.0` (`B06 D7`). Also close `B06/S1` medium findings (`#130` to `#137`) and `#196` before `B06/S3` (`index D34`). Track medium delta findings (`#209` to `#216`) for follow-up remediation and defer low findings (`#217` to `#225`) to `v1.1`.

## Delta Threat Model

This delta threat model extends `docs/reference/b06-s1-security-audit.md` across the four security surfaces added after commit `16cff37`.

### Added Assets

- **Shared OS surface metadata:** Paired Host names, Device Group names, stable UUIDs, and cached power states stored in App Group `group.uk.co.comonad.vetro`.
- **No-Session power control authority:** Short authenticated Noise `0x04` connections that lock or sleep a paired Mac without opening a live Session.
- **LAN wake hardware identifiers:** Paired Mac Ethernet MAC addresses stored in Client Keychain and broadcast in IEEE 802.3 magic packets on UDP port 9.
- **Opt-in Mac login password:** Local macOS login password stored in the Host Keychain for opt-in iPhone biometric Lock Screen unlock (`ADR 0013`).

### Added Trust Boundaries

1. **Client extension and App Group boundary:** `VetroWidgets` reads `WidgetSnapshotPayload` from `group.uk.co.comonad.vetro` while locked or unlocked, with 0 Keychain secrets.
2. **OS intent and lock boundary:** Siri Shortcuts, Widgets, and Control Center run App Intents across iPhone lock, App Lock, and Keychain state changes.
3. **Short power `0x04` handshake boundary:** Unauthenticated network peers can initiate `0x04` Noise handshakes over LAN QUIC, Tailscale QUIC, and Cloudflare Dual-WSS.
4. **LAN broadcast egress boundary:** `WakeOnLANClient` and `UDPWakeOnLANBroadcaster` must emit UDP port 9 magic packets only on active private physical LAN interfaces.
5. **macOS Lock Screen and Secure Input boundary:** `HostSessionController`, `InputEngine`, and `HostBiometricUnlockCoordinator` separate blocked regular input from opt-in ADR 0013 unlock typing.

### Added Adversary Capabilities

- **Opportunistic physical attacker with an iPhone:** Taps Lock Screen widgets, runs Siri phrases or Shortcuts, or enrolls a new biometric using a known passcode.
- **Compromised paired Client (copied static X25519 key):** Sends protocol 11 frames, regular `.input` frames while locked, invalid unlock approvals, or parallel `0x04` power requests.
- **Passive or active network attacker on LAN or Quick Tunnel:** Opens unbounded concurrent `0x04` channels, sends multi-megabyte pre-auth frames, or stalls handshake writes.
- **Local Fast User Switching or fast local unlock race:** Another macOS user owns the active console, or Apple Watch Auto Unlock clears `loginwindow` mid-typing.

### Non-Bypass Invariants

- Noise encryption stays active inside every transport, including `0x04` short power actions and Wake-on-LAN readiness probes.
- Regular Session `.input` never injects keystrokes into macOS Lock Screen or Secure Event Input.
- Opt-in Mac biometric unlock obeys `ADR 0013` and stores 0 password bytes on Client or App Group. Disable or any peer revocation erases the Host Keychain password.
- Wake-on-LAN sends 0 packets when blocked by lock, pairing, entitlement, MAC, or off-LAN state. It never leaks magic packets over VPN or cellular routes.

## Surface-by-Surface Delta Audit Summary

### Surface A: B08/S1 App Group Privacy, URL Allowlist, and OS Launch Surfaces

Verified controls:

- **Zero secrets in App Group snapshots:** `apps/ClientApple/WidgetShared/WidgetHostSnapshot.swift:12, 66-85, 167-169, 250-295` derives deterministic domain-separated SHA-256 UUIDs (`"vetro.widget.host.id.v1"`) and stores only names, group IDs, power states, and timestamps. Storage caps enforce 64 Hosts, 64 Device Groups, and 65,536 bytes.
- **Lock Screen and Control Center redaction:** `apps/ClientApple/WidgetShared/VetroControlIntents.swift:17-48`, `apps/ClientApple/Widgets/VetroHostWidget.swift:130-265`, and `apps/ClientApple/Widgets/VetroControlCenterWidget.swift:36-108` render generic `"Vetro"` labels on Lock Screen and Control Center and apply `.privacySensitive()` to Home Screen names.
- **Strict launch URL allowlist:** `apps/ClientApple/WidgetShared/WidgetLaunchRoute.swift:44-140` enforces exact lowercase `vetro://connect?host=<UUID>` and `vetro://connect?group=<UUID>` with strict 36-character ASCII hex UUID parsing. It rejects `vetro://pair`, `vetro://cf-access-callback`, credentials, ports, paths, extra query items, and fragments.
- **Release linkage and privacy manifest audits:** `scripts/verify-client-release-archive.sh` verifies `VetroWidgets` framework isolation, `PrivacyInfo.xcprivacy` required-reason APIs (`1C8F.1`), and signed Release entitlements.

Findings on Surface A: `#217` (Low).

### Surface B: B08/S2 Short Noise `0x04` Power Actions and Background Intents

Verified controls:

- **Dedicated `0x04` Noise handshake and domain separation:** `Sources/NetworkAdapters/HandshakeWireCodec.swift:168-193` and `HostSessionArbiter+PowerAction.swift:45-171` use fresh ephemeral Noise `IK` exchanges with domain-separated tags `"vetro-power-confirm-v1"` and `"vetro-power-ready-v11"`.
- **Single-frame power allowlist:** `Sources/NetworkAdapters/HostSessionArbiter+PowerAction.swift:267-279` accepts only `.lockMac` and `.sleepMac` control frames and closes the channel after one encrypted reply.
- **No-retry sleep safety:** `Sources/NetworkAdapters/ClientQuicTransport+PowerAction.swift:66-71`, `ClientDualWebSocketTransport+PowerAction.swift:71-75`, and `ShortPowerActionClient.swift:54-62, 194-200, 349-350` stop route search on `.powerActionReplyUncertain` after power-frame submission.
- **Tier and authentication enforcement:** `Sources/NetworkAdapters/ShortPowerActionClient.swift:212-304` blocks Free-tier extra Hosts and Cloudflare routes. `apps/ClientApple/WidgetShared/VetroControlIntents.swift:269-299` and `apps/ClientApple/Intents/VetroPowerIntents.swift:283-348` declare `.requiresAuthentication` on power intents and check Face ID lock plus Keychain availability before sending.

Findings on Surface B: `#208` (High), `#209` (Medium), `#210` (Medium), `#211` (Medium), `#218` (Low), `#219` (Low), `#220` (Low), `#221` (Low).

### Surface C: B18/S1 LAN Wake-on-LAN Protocol, Broadcaster, and Keychain Isolation

Verified controls:

- **Strict MAC and magic packet validation:** `Sources/CoreProtocol/WakeOnLAN.swift:1-142` accepts only 6-byte non-zero unicast MACs. It caps `HostWakeInfo` at 1 to 4 entries and builds 102-byte magic packets.
- **Pairing v2 and Session gating:** `Sources/CryptoNoise/PairingPayload.swift:56-68, 128-194` enforces the 4,096-character URI cap and strict unicast MAC parsing. `Sources/CoreProtocol/SessionStateMachine.swift:200-266` allows tag `45` only from Host to Client after `.welcome` when bit 11 negotiates.
- **Keychain-only storage and multicast entitlement gate:** `apps/ClientApple/Security/ClientKeychainStore.swift:42-99` enforces `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` on paired Host records with 0 MAC bytes in App Group snapshots. `apps/ClientApple/Security/WakeOnLANEntitlementChecker.swift:26-57` requires `VetroMulticastEntitlementConfigured` and a boolean `true` `com.apple.developer.networking.multicast` entitlement when `embedded.mobileprovision` exists.
- **Authenticated readiness probe and intent authentication:** `Sources/NetworkAdapters/WakeOnLANClient.swift:100-110` confirms wake via authenticated Noise `ClientQuicTransport.probe`, and `apps/ClientApple/Intents/VetroPowerIntents.swift:340-365` sets `.requiresAuthentication` on `WakeHostIntent`.

Findings on Surface C: `#207` (High), `#211` (Medium), `#225` (Low).

### Surface D: B18/S4 Opt-In Biometric Lock Screen Unlock and Capture Recovery

Verified controls:

- **Zero password bytes on wire or audit log:** `Sources/CoreProtocol/ControlMessage.swift:118-122` and `Sources/CoreProtocol/BiometricUnlock.swift:1-137` define fixed-length tags `46` to `50` with 0 password or free-text fields. `apps/HostMac/Care/HostAuditLog.swift:50-120` records metadata-only audit entries with 0 password bytes.
- **Single-use challenges and constant-time comparison:** `apps/HostMac/Security/HostBiometricUnlockCoordinator.swift:225-295` and `HostBiometricUnlockCoordinator+Evaluation.swift:165-259` use 256-bit CSPRNG nonces, constant-time comparison, `(sessionID, peerPublicKeyHex, requestID, challengeID, nonce)` binding, single-use consumption, an `isEvaluationInFlight` guard, and a 3-attempt limit.
- **iPhone-only fresh biometry:** `apps/ClientApple/Security/MacUnlockBiometricAuthenticator.swift:27-77` restricts unlock to iPhone and creates a fresh `LAContext` with `touchIDAuthenticationAllowableReuseDuration = 0`. It requires biometry with no passcode fallback.

Findings on Surface D: High `#204` to `#206`, Medium `#212` to `#216`, and Low `#222` to `#224`.

## Findings Register

| Audit ID | Issue | Severity | Surface | Gate | Primary Locations | Summary |
|---|---|---|---|---|---|---|
| DAUD-01 | `#204` | High | D | `B06/S4` (blocks v1.0.0) | `HostSessionController+Session.swift:188-200`, `HostSessionController+UnlockCaptureRecovery.swift:194-224`, `InputEngine.swift:175-193` | Regular Session `.input` bypasses Remote Unlock opt-in and injects directly into macOS Lock Screen and Secure Event Input |
| DAUD-02 | `#205` | High | D | `B06/S4` (blocks v1.0.0) | `HostPowerControl.swift:91-98`, `HostUnlockPasswordStore.swift:249-278`, `HostBiometricUnlockCoordinator+Evaluation.swift:72-104`, `EventInjector.swift:133-139, 340-352` | Unlock password injection omits console ownership, login-done, Secure Event Input, isolated zeroed flags, and a pre-Return settle before its existing recheck |
| DAUD-03 | `#206` | High | D | `B06/S4` (blocks v1.0.0) | `SystemKeychainRecordBackend.swift:217-229`, `HostBiometricUnlockCoordinator.swift:136-138, 182-212`, `RemoteUnlockSection.swift:41-49` | Stored Mac password survives disable or revocation across profiled Data Protection Keychain upgrades and transient erase failures |
| DAUD-04 | `#207` | High | C | `B06/S4` (blocks v1.0.0) | `WakeOnLANBroadcaster.swift:36-61, 75-85, 168-265`, `WakeOnLANClient.swift:208-227, 281-306`, `VetroWakeCoordinator.swift:139-147` | Unbound Wake-on-LAN UDP socket omits `IP_BOUND_IF` and `IP_TTL = 1`, admits invalid masks or public IPv4, and reuses stale LAN targets on bursts 2 and 3 |
| DAUD-05 | `#208` | High | B | `B06/S4` (blocks v1.0.0) | `HostQuicServer.swift:240-244`, `HostDualWebSocketServer.swift:210-218, 455-461`, `HostSessionArbiter+PowerAction.swift:45-122`, `HostSessionArbiter+ControlWriter.swift:11-13`, `HostDualWebSocketChannel.swift:14-16` | Unbounded concurrent `0x04` handshakes and 4 MB pre-auth and handshake confirmation reads enable Host memory and CPU exhaustion |
| DAUD-06 | `#209` | Medium | B | Follow-up | `HostSessionArbiter+PowerAction.swift:71, 140`, `HostSessionArbiter+Handshake.swift:448, 468-469`, `HostQuicServer.swift:382`, `HostDualWebSocketServer.swift:488` | Host short power handshake writes and handshake rejection writes run without socket write deadlines |
| DAUD-07 | `#210` | Medium | B | Follow-up | `HostSessionController+ShortPower.swift:18-35, 85-96`, `HostSessionArbiter+PowerAction.swift:283-314`, `HostSessionArbiter+PairingSaves.swift:56-75` | Short Sleep drops active Session sleep holds before peer verification finishes, and short power execution can race peer revocation |
| DAUD-08 | `#211` | Medium | B, C | Follow-up | `VetroPowerIntents+Fallback.swift:20-31`, `VetroWakeCoordinator.swift:283-295` | Background fallback power and wake intents omit protected-data unavailability cancellation and hardcode lock generation 0 |
| DAUD-09 | `#212` | Medium | D | Follow-up | `HostBiometricUnlockCoordinator.swift:225-289`, `HostBiometricUnlockCoordinator+Evaluation.swift:49-54, 165-234` | Invalid unlock approvals leave active challenges alive, flood the 1 MiB Host audit log without throttling, and typing ignores audit failures |
| DAUD-10 | `#213` | Medium | D | Follow-up | `HostBiometricUnlockCoordinator+Evaluation.swift:12, 31, 177, 184-186` | Biometric unlock enforces its 30-second challenge TTL and 60-second rate limit with wall-clock time instead of monotonic time |
| DAUD-11 | `#214` | Medium | D | Follow-up | `FaceIDLockController.swift:234-267` | Ending an external biometric Mac unlock prompt while the Client scene stays inactive leaves App Lock unlocked and unblanked |
| DAUD-12 | `#215` | Medium | D | Follow-up | `MacUnlockBiometricAuthenticator.swift:41-77` | Client Mac unlock omits `evaluatedPolicyDomainState` or `.biometryCurrentSet` pinning against newly passcode-enrolled biometrics |
| DAUD-13 | `#216` | Medium | D | Follow-up | `HostSessionController+DisplayFocusHelpers.swift:417-450`, `HostSessionController+UnlockCaptureRecovery.swift:120-128, 166-170` | Display reconfiguration restarts capture after `SCStreamErrorUserStopped`, and user-stopped handlers leave the input surface active |
| DAUD-14 | `#217` | Low | A | Follow-up (`v1.1`) | `VetroAppIntents.swift:54-95`, `VetroControlIntents.swift:212-265` | `ConnectToHostIntent`, `ConnectToGroupIntent`, and `LaunchVetroControlIntent` omit `.requiresAuthentication` while entity queries read shared snapshots |
| DAUD-15 | `#218` | Low | B | Follow-up (`v1.1`) | `HostSessionController+ShortPower.swift:47-63` | Host executes overlapping `executeShortLock` requests concurrently without a single-flight guard |
| DAUD-16 | `#219` | Low | B | Follow-up (`v1.1`) | `WorkspaceStore+OSSurfacePower.swift:295-309` | Short Sleep does not cancel active automatic failover when the Client is reconnecting or waiting for network |
| DAUD-17 | `#220` | Low | B | Follow-up (`v1.1`) | `WorkspaceStore+CloudflareAuth.swift:144-147`, `WorkspaceStore+OSSurfacePower.swift:20-55` | `removeHost` does not cancel active short power intent tasks or deferred Control Center power requests for the removed Mac |
| DAUD-18 | `#221` | Low | B | Follow-up (`v1.1`) | `ClientQuicTransport+PowerAction.swift:73-80`, `ClientDualWebSocketTransport+PowerAction.swift:77-84` | Fallback `0x03` older-Host probe skips `canSendPowerFrame()` after caller lock or cancellation |
| DAUD-19 | `#222` | Low | D | Follow-up (`v1.1`) | `HostSessionController+UnlockCaptureRecovery.swift:194-224` | Active biometric unlock challenge survives physical unlock and relock within the 30-second challenge TTL |
| DAUD-20 | `#223` | Low | D | Follow-up (`v1.1`) | `HostUnlockPasswordStore.swift:42-57`, `RemoteUnlockSection.swift:79-80, 140-156` | `HostUnlockPasswordStore.loadPassword()` leaves raw password `Data` unzeroed and setup sheet lacks `.onDisappear` clear |
| DAUD-21 | `#224` | Low | D | Follow-up (`v1.1`) | `WorkspaceStore+Policy.swift:250-256`, `WorkspaceStore+MacUnlock.swift:152-198` | Entitlement downgrade to `.readOnlyDueToTierLimit` does not cancel an in-flight biometric Mac unlock flow |
| DAUD-22 | `#225` | Low | C | Follow-up (`v1.1`) | `WorkspaceStore+WakeOnLAN.swift:147-160`, `WakeOnLANClient.swift:21-41`, `HostNetworkAddressResolver.swift:54-62` | Overlapping `WakeHostIntent` runs lack deduplication, `WakeOnLANRequest` leaves MAC lists unclamped, and Host MAC selection includes `169.254.*` interfaces |

## Acceptance Criteria

- The delta security audit covers all four `B08` and `B18` surfaces, records a clean-room check of 0 matches, and passes STE with 0 deny findings. It records a release-gate verdict and files one severity-tagged GitHub issue per concrete finding (`#204` to `#225`) [criterion:B06-DELTA-AUDIT-1].

## Controls

| Criterion | Control | Test File | Test |
|---|---|---|---|
| B06-DELTA-AUDIT-1 | `os-surface-power-intents` | `apps/ClientAppleTests/VetroPowerIntentsTests.swift` | "Power intents run over short Noise with 0 frames" |
| B06-DELTA-AUDIT-1 | `wake-on-lan-client` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` | "WakeOnLANBroadcastTargets selects LAN subnets and excludes virtual adapters" |
| B06-DELTA-AUDIT-1 | `host-biometric-unlock` | `apps/HostMacTests/HostBiometricUnlockTests.swift` | "Default-off Host refuses unlock with 0 typed keys and logs refusal" |

## Formal Models

- `formal/OSSurfaceLaunchSafety.tla`, `formal/ShortNoisePowerAction.tla`, `formal/WakeOnLANSafety.tla`, and `formal/BiometricUnlockSafety.tla` model the safety invariants for `B08` and `B18`.
- `#205` (`DAUD-02`), `#206` (`DAUD-03`), and `#207` (`DAUD-04`) document concrete gaps against `BiometricUnlockSafety.tla` and `WakeOnLANSafety.tla`.
- `#204` (`DAUD-01`) covers regular `.input` separation outside `BiometricUnlockSafety.tla`. `#208` (`DAUD-05`) covers unauthenticated `0x04` concurrency and frame-size bounds outside `ShortNoisePowerAction.tla`.
- All five High findings (`#204` to `#208`) block `v1.0.0` until each closes in its own remediation PR.
