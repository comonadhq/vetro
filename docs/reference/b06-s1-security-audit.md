# B06/S1 Internal Protocol Security Audit, Threat Model, and Verification Contract

This document records the internal v1.0 security audit (`index D26`), threat model, severity-ranked findings, and verification criteria for `B06/S1`.
Audited commit: `16cff37` on protocol version 11 (`ControlMessage.currentProtocolVersion == 11`).
Every cited file and line range was opened and verified directly in source code.

## Executive Verdict

- **Critical findings:** 0.
- **High findings:** 7 (`#123`, `#124`, `#125`, `#126`, `#127`, `#128`, `#129`).
- **Medium findings:** 9 (`#130`, `#131`, `#132`, `#133`, `#134`, `#135`, `#136`, `#137`, `#138`).
- **Low findings:** 11 (`#139`, `#140`, `#141`, `#142`, `#143`, `#144`, `#145`, `#146`, `#147`, `#148`, `#149`).
- **Clean-room status:** 0 references to external commercial origins across `Sources/`, `apps/`, `Packages/`, and `docs/`.
- **Release-gate verdict:** `B06/S2` is required before `v1.0.0`. Close all 7 high findings (`#123` to `#129`) in separate PRs before tagging `v1.0.0`. Also close `#138` (macOS Host third-party license notices) before public `VetroHost.dmg` distribution in `B06/S3` (`#16`).

## Threat Model

### Assets

- **Host display and audio streams:** Live screen pixels, focused window pixels, system audio, and clipboard contents on the paired Mac.
- **Host control authority:** Synthetic keyboard, mouse, trackpad, media keys, virtual displays, remote lock, remote sleep, file drops, and Care cache or app removal.
- **Cryptographic identities and tokens:** Host and Client Curve25519 static keys, pairing pre-shared keys, and Tailnet sealing keys. Also Cloudflare Access JWTs, Service Tokens, and tunnel secrets.
- **Client workspace privacy:** Cached video frames, paired Host inventory, and active remote Sessions when an iPhone or iPad leaves the owner's hand.

### Trust Boundaries

1. **Untrusted network boundary:** LAN Wi-Fi, Tailscale DERP relays, Cloudflare edge servers, and public internet paths between Client and Host. Every application frame crosses this boundary inside Noise AEAD encryption.
2. **Transport admission boundary:** Tailnet `/whois` policy (`HostSessionArbiter+Tailscale.swift`), Cloudflare Access JWKS validation (`CloudflareAccessJWKSValidator.swift`), and Quick Tunnel Host approval (`HostSessionArbiter+Approvals.swift`).
3. **Host OS and TCC boundary:** macOS Screen Recording permission, macOS Accessibility permission, Lock Screen, Secure Input, FileVault, and local same-UID processes.
4. **Host filesystem boundary:** `CarePolicy` allowlist containment, descriptor-relative file operations (`openat`, `O_NOFOLLOW`, `fstatat`), and Downloads staging isolation.
5. **Client device and App Store boundary:** Biometric App Lock, App Switcher privacy blanking, StoreKit 2 entitlement verification, and Guideline 3.1.1 self-build separation.

### Adversary Capabilities

- **Passive or active network attacker:** Observes, replays, drops, or injects packets on Wi-Fi, Tailscale relays, or Cloudflare proxies. The attacker holds no Noise static keys.
- **Revoked or untrusted paired Client:** Previously held a valid paired static key, or attempts to bypass protocol version negotiation, view-only limits, or Care allowlists.
- **Opportunistic physical attacker:** Gains brief physical access to an unlocked iPhone or iPad while App Lock is enabled, or photographs an older QR pairing screen.
- **Same-UID unprivileged macOS process:** Runs on the Host Mac without TCC grants and attempts to hijack Host child processes (`cloudflared`) or race Care file operations.

### Non-Bypass Invariants

- Noise encryption stays active inside every transport, including loopback, Tailnet relays, and Cloudflare Dual-WSS.
- Vetro respects macOS Screen Recording and Accessibility TCC permissions and includes zero Lock Screen, Secure Input, or FileVault bypass code.
- StoreKit Client builds exclude external self-build purchase links per App Store Guideline 3.1.1.

## Surface-by-Surface Audit Summary

### Surface 1: Noise Cryptography, Transport Encryption, and Protocol v11

Verified controls:

- **Noise pattern fidelity:** `Sources/CryptoNoise/SymmetricState.swift:11-57` and `HandshakeState.swift:61-336` implement `Noise_IK` and `Noise_IKpsk2` with `mixKey(e)` and `mixKeyAndHash(psk)`. `NoiseKeyPair.swift:78-87` rejects all-zero Curve25519 shared secrets.
- **Constant-time comparisons:** `NoiseKeyPair.swift:29-31, 127-129, 192-209` and `TransportSession.swift:79-85` use constant-time equality for keys, PSKs, peer allowlists, and Dual-WSS binding tokens.
- **Nonce safety and AEAD semantics:** `CipherState.swift:43-69, 119-131` formats 4-zero plus 64-bit little-endian nonces and refuses `UInt64.max` (`.nonceExhausted`). Failed decrypts leave `receiveNonce` unchanged.
- **Dual-WSS HKDF domain separation:** `SymmetricState.swift:77-96` derives media subsession keys and `bindingToken` from `"vetro-dual-wss-media-v1"`, separate from control `split()`, and authenticates `bindID` as ChaChaPoly associated data (`HandshakeState.swift:146-148`, `HostDualWebSocketServer+Media.swift:260-263, 328-331`).
- **Zero plaintext fallback:** LAN QUIC (`HostQuicServer.swift:445`), Tailnet relay QUIC (`HostTailnet.swift:268-294, 326-334`), and Dual-WSS (`HostDualWebSocketServer.swift:196-200`, `ClientDualWebSocketTransport.swift:56`) require Noise completion before application frames.
- **Protocol v11 readiness and feature negotiation:** `HandshakeWireCodec.swift:162-193` enforces `"vetro-ready-v11"`, `"vetro-media-ready-v11"`, and `"vetro-media-probe-ok-v11"`. `ControlMessage+FeaturesCodec.swift:13-57` validates version 11 before reading the 8-byte `ProtocolFeatureSet`. `SessionStateMachine.swift:155-170` computes `negotiatedFeatures` once per Session and rejects a second `hello` or `welcome`.

Findings on Surface 1: `#123` (High), `#131` (Medium), `#139` (Low), `#140` (Low), `#141` (Low), `#143` (Low).

### Surface 2: Pairing Tickets, Key Pinning, SAS, and Peer Revocation (`REVOKE-1`)

Verified controls:

- **120-second TTL and atomic consumption:** `Sources/NetworkAdapters/PairingRegistry.swift:73-106` clamps ticket lifetime to 1 to 120 seconds and transitions `.active` to `.consumed` inside actor isolation, preventing double use. `PairingPayload.swift:118-120` rejects expired QR URIs on Client.
- **SAS binding and fail-closed approval:** `TransportSession.swift:64-77` derives the 6-digit SAS from `hkdf2(handshakeHash, "vetro-sas-v1")`. Default `manualSASVerifier` and `quickTunnelApprovalVerifier` return `false` (`HostSessionArbiter.swift:281-282`). Manual and Quick Tunnel pairing block peer save until explicit Host approval (`HostSessionArbiter+Handshake.swift:127-161`).
- **Static key pinning:** `HostIdentityStore.swift:23-34` persists the Host static key without ephemeral fallback on Keychain failure (`HostSessionController.swift:322-328, 475-496`). Client pins the 256-bit Host public key in Keychain (`ClientKeychainStore.swift:267-373`) across all routes.
- **`REVOKE-1` race fence:** `HostSessionArbiter+Handshake.swift:187-241` and `HostSessionArbiter+PairingSaves.swift:54-85` bracket pairing saves against concurrent revocation and persist durable `HostRevokeMarks`. `KeychainPeerStore.swift:180-199` keeps node updates atomic, listeners replay pending marks on startup (`HostQuicServer.swift:229`, `HostDualWebSocketServer.swift:190`), and `Tests/NetworkAdaptersTests/PairingRevokeRaceTests.swift` covers the race.
- **Client Keychain accessibility:** `apps/ClientApple/Security/ClientKeychainStore.swift:42-99` enforces `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` on every Client Keychain item.

Findings on Surface 2: `#124` (High, `REVOKE-1` active lane stall and delete-failure fail-open), `#130` (Medium), `#142` (Low), `#149` (Low).

### Surface 3: Embedded Tailnet Node, `/whois` Policy, and Sign-In Lifecycle

Verified controls:

- **Sealed state at rest and plaintext lock-out:** `Packages/VetroTailnet/go/node/statestore.go:35-108` seals tsnet state in `vetro-node.state` with AES-256-GCM (`"VTS1"` AAD, mode `0600`). `Packages/VetroTailnet/go/node/node.go:48-56, 84, 97-98, 144-157` discards Go logs, refuses startup if plaintext disk tsnet features are linked (`build-tags:1`), and unsets `TS_*` secret env vars.
- **Loopback relay isolation:** Host relay binds to `127.0.0.1` (`HostTailnet.swift:281-282`, `QuicFraming.swift:368-371`) and filters packets to Tailscale CIDRs (`relay.go:19-22, 164-167`). Go checks `/whois` before allocating flows (`node.go:285-293`) and caps flows at 64 total and 4 per node (`relay.go:214-273`). Client packet path binds `127.0.0.1:0` and locks replies to the first loopback sender (`packetpath.go:12, 58-68`).
- **`/whois` fail-closed policy:** `HostSessionArbiter+Tailscale.swift:41-92, 155-288` enforces a 3-second timeout, fails closed on error, and evicts disallowed sessions on policy changes. `AccessPolicy.swift:128-151` admits only untagged signer nodes unless opt-in is enabled.
- **Key expiry and remote approval allowlist:** `TailnetNodeRuntime.swift:14-29, 255-306` closes sessions on key expiry and deletes state files on reset (`HostTailnet.swift:66-87`). `TailnetApprovalURL.swift:31-86` pins remote `clientSignInRequest` URLs strictly to `https://login.tailscale.com/a/[A-Za-z0-9_-]+` on LAN only.

Findings on Surface 3: `#125` (High), `#132` (Medium), `#133` (Medium), `#134` (Medium), `#144` (Low).

### Surface 4: Cloudflare Dual-WSS, Access JWKS, JWT Storage, and `cloudflared` Isolation

Verified controls:

- **JWT algorithm allowlist and claims check:** `CloudflareAccessJWKSValidator.swift:70, 307-426` caps JWTs at 16 KiB, permits only `RS256` and `ES256`, and rejects `none` and `HS256`. It checks `kid`, `kty`, and `crv == "P-256"`, while `AccessPolicy.swift:61-82` enforces `iss`, `aud`, `exp`, `nbf`, and email allowlists.
- **Dual-WSS loopback bind and policy eviction:** `HostDualWebSocketServer.swift:196-200` binds to `127.0.0.1` and checks Access JWTs on control, media, and callback paths. Policy updates bump `serverEpoch` to evict active tunnel sessions (`HostSessionController+CloudflareAccess.swift:55-77`, `HostDualWebSocketServer+Media.swift:430-477`).
- **No-shell process launch and Keychain secrets:** `CloudflaredSupervisor.swift` and `CloudflaredSupervisor+LocalNamedTunnel.swift:25, 59` run `Process.executableURL` with argument arrays and env-var tokens. Secrets live in Keychain (`HostCloudflareConfigStore.swift:98-224`), descriptions redact tokens, and sign-in URLs pin to `https://dash.cloudflare.com/argotunnel` (`CloudflareSignIn.swift:178-249`).
- **Quick Tunnel gating:** Quick Tunnel stays off by default and caps idle time at 4 hours (`AccessPolicy.swift:154, 163`). Explicit Host approval is required within ticket TTL (`HostSessionController+Cloudflare.swift:152`, `HostSessionArbiter+Approvals.swift:201-225`).

Findings on Surface 4: `#126` (High), `#127` (High), `#135` (Medium), `#136` (Medium), `#137` (Medium), `#143` (Low).

### Surface 5: Host Care Allowlist, Power, View-Only, InputEngine, and TCC Respect

Verified controls:

- **Care allowlist and descriptor-relative operations:** `CarePolicy.swift:174-405` rejects NUL bytes, `..`, symlinks, containers, Apple paths, audit logs, `VetroHost`, running apps, and immutable files. `CareFiles+Lookup.swift:50-279` and `CareFiles+Staging.swift:12-483` walk roots via `openat(..., O_DIRECTORY | O_NOFOLLOW)` and stage in `0700` same-parent directories. They re-verify `(st_dev, st_ino)` identity, unlink only caches or logs, and move apps only to same-device Trash (`renameatx_np`).
- **Care single-use fencing and audit log hygiene:** `CarePreviewLedger` (`CarePolicy.swift:127-166`) and `HostCareAuthorityGate` (`HostCareState.swift:17-126`) fence confirmations by monotonic generation and hold the mutex across socket send (`HostSessionArbiter+ControlWriter.swift:164, 217-224`). `HostAuditLog.swift:15-128, 179-315` enforces a 1 MiB cap, 1 backup file, `0700`/`0600` permissions, pre-mutation `"started"` fsync reservations, and metadata-only entries with zero secret bytes.
- **Host Power and Session Hold:** `HostSessionHold.swift:89-249` ties IOKit sleep assertions to `sessionID` and releases them on every Session end path. `handleSleepMac` synchronizes sleep inside `HostSessionArbiter.tryPerformSleepForActiveSession` (`HostSessionArbiter+Termination.swift:164-182`).
- **InputEngine and OS TCC boundaries:** `InputEngine.swift:179-197`, `InputEngine+SurfaceSafety.swift:95-202`, and `HostWindowGeometryChecker.swift:14-119` check active Session, `AXIsProcessTrusted()`, surface revision, window bounds, occlusion, and frontmost PID. Held inputs release on every transition, and zero Lock Screen, Secure Input, or FileVault bypass code exists.

Findings on Surface 5: `#123` (High), `#128` (High), `#145` (Low), `#146` (Low), `#147` (Low).

### Surface 6: Client Privacy Lock, Billing Isolation, Privacy Manifest, and Notices

Verified controls:

- **Background privacy cover and iOS 27 video flush:** `WindowPrivacyCoverCoordinator.swift:22-82` installs synchronous opaque `UIWindow` covers on scene deactivation and backgrounding. `AVSampleBufferDisplaySink.swift:90-161` flushes with `removingDisplayedImage: true` and detaches and replaces the `AVSampleBufferDisplayLayer` to clear retained frames on iOS 27. Locked Sessions drop video, audio, and clipboard updates, block input, dismiss sheets, and invalidate failover (`WorkspaceStore+Lifecycle.swift:59-83`, `WorkspaceStore+Policy.swift:296-302`).
- **StoreKit 2 and Guideline 3.1.1 UI isolation:** `EntitlementMode.swift:8-14` binds `.selfBuilt` strictly to `-DVETRO_DISABLE_BILLING` (`Config/SelfHosted.xcconfig:3`). `StoreKitEntitlementAdapter.swift:388-458` verifies StoreKit 2 transactions and skips billing APIs in self-built mode. StoreKit UI screens contain zero clickable external self-build links, and self-build instructions stay isolated in `docs/self-building.md`.
- **iOS privacy manifest accuracy:** `apps/ClientApple/PrivacyInfo.xcprivacy:1-65` declares `NSPrivacyTracking = false`, `DeviceID` plus `UserID` for app functionality, and exact Required Reason APIs (`CA92.1`, `C617.1`, `3B52.1`, `35F9.1`), confirmed against `nm -u` symbols of `libVetroTailnetGo.a` (`ios-arm64`).
- **iOS third-party notices:** `apps/ClientApple/Resources/ThirdPartyNotices.json` covers Go `1.27.4` plus all 26 `GOOS=ios` linked Go modules, disjoint from the 70 unlinked modules, with zero `web-client-prebuilt` assets.

Findings on Surface 6: `#129` (High), `#138` (Medium), `#148` (Low).

## Findings Register

| Audit ID | Issue | Severity | Surface | Gate | Primary Locations | Summary |
|---|---|---|---|---|---|---|
| AUD-01 | `#123` | High | 1, 5 | `B06/S2` (blocks v1.0.0) | `HostSessionArbiter+SessionLifecycle.swift:278`, `HostSessionController+DisplayFocus.swift:251-258, 475` | Host creates `SessionStateMachine` with `requiresNegotiation: false`, permitting pre-`hello` display capture, virtual displays, window lists, and HID input |
| AUD-02 | `#124` | High | 2 | `B06/S2` (blocks v1.0.0) | `HostSessionArbiter+PairingSaves.swift:54-85, 189-203`, `HostSessionArbiter+Handshake.swift:259-265` | `REVOKE-1` revocation stalls active control and media teardown on socket write or media bind timeouts and fails open if `peerStore.revokePeer` throws |
| AUD-03 | `#125` | High | 3 | `B06/S2` (blocks v1.0.0) | `TailnetLibraryMapping.swift:61`, `HostSessionController+RemoteSetup.swift:343-352`, `TailnetSignInSheetView.swift:36-50, 194-196` | Unvalidated Tailnet `signInURL` opens via `NSWorkspace.shared.open` on Host and `SFSafariViewController` on Client |
| AUD-04 | `#126` | High | 4 | `B06/S2` (blocks v1.0.0) | `CloudflaredBinaryProvider.swift:91-119, 131-162` | Cached and bundled `cloudflared` executables run without binary SHA-256 or macOS code-signature checks (local TCC escalation) |
| AUD-05 | `#127` | High | 4 | `B06/S2` (blocks v1.0.0) | `WorkspaceStore.swift:356-371`, `CloudflareAuthStore.swift:82-96` | `WorkspaceStore.removeHost` never clears Cloudflare Access JWTs or Service Tokens from Keychain |
| AUD-06 | `#128` | High | 5 | `B06/S2` (blocks v1.0.0) | `HostSessionController+InputPolicy.swift:167-227`, `HostSessionController+Care.swift:60-122`, `HostSessionController+Power.swift:216-253` | Live macOS Accessibility revocation leaves `isForcedViewOnly` stale, permitting Care, Power, File Drop, Clipboard Push, and Virtual Display actions |
| AUD-07 | `#129` | High | 6 | `B06/S2` (blocks v1.0.0) | `FaceIDLockController.swift:106-126, 140-158, 177-191` | Client App Lock starts unlocked on cold launch after force-quit and lets an attacker disable App Lock without biometry |
| AUD-08 | `#130` | Medium | 2 | Follow-up | `PairingRegistry.swift:63-117`, `HostSessionArbiter.swift:396-415, 477-484`, `PairDeviceSheet.swift:196-200` | Superseded, dismissed, and post-`stopHosting` QR pairing tickets remain redeemable for 120 seconds |
| AUD-09 | `#131` | Medium | 1 | Follow-up | `HostSessionArbiter+Handshake.swift:243-286`, `HostSessionArbiter+Approvals.swift:56-86` | Replaying a captured `Noise_IK` reconnect message 1 reserves the exclusive pending handshake slot before confirmation (`.hostBusy` DoS) |
| AUD-10 | `#132` | Medium | 3 | Follow-up | `HostQuicServer.swift:273-294, 434-443`, `HostSessionArbiter+Tailscale.swift:41-92` | OS LAN listener queries embedded `HostTailnet` `/whois` for CGNAT or system Tailscale source IPs |
| AUD-11 | `#133` | Medium | 3 | Follow-up | `HostSessionController+Tailscale.swift:84-97`, `RemoteAccessPane.swift:158-191`, `HostQuicServer.swift:65` | Host Tailnet policy picker leaves `.anyOnlineTailnetPeer` active until Apply, and convenience `HostQuicServer.init` defaults permissively |
| AUD-12 | `#134` | Medium | 3 | Follow-up | `VetroHostApp.swift:78-104`, `HostTailnetStateKeyStore.swift:5-35`, `ClientTailnetStateKeyStore.swift:4-26` | Host Tailnet state dir lacks backup exclusion and sign-out keeps the Keychain sealing key without rotation |
| AUD-13 | `#135` | Medium | 4 | Follow-up | `HostDualWebSocketServer+Media.swift:148-186`, `CloudflareAccessWebSignIn.swift:73-81, 183` | `/v1/auth/callback` lacks cross-site and post-validation epoch checks, and `ASWebAuthenticationSession` persists Safari cookies |
| AUD-14 | `#136` | Medium | 4 | Follow-up | `CloudflaredSupervisor.swift:77-128`, `CloudflaredSignInProvisioner.swift:103-104, 148-167, 251-266` | `cloudflared` inherits full parent env, skips `SIGKILL` exit wait before cleanup, and leaves crashed temp secret dirs |
| AUD-15 | `#137` | Medium | 4 | Follow-up | `CloudflareAccessJWKSValidator.swift:43-112, 381`, `AccessPolicy.swift:50-55`, `CloudflaredProvisioningAdapters.swift:118-183` | JWKS and Cloudflare API clients use `URLSession.shared` with redirects and full buffering, loose host or path checks, and duplicate-key trap in `extractJWT` |
| AUD-16 | `#138` | Medium | 6 | Before public DMG (`#16`) | `project.yml:225-296`, `scripts/package-host-dmg.sh:307-318`, `Packages/VetroTailnet/go/capi/notices_test.go:678-703` | `VetroHost.app` and `VetroHost.dmg` ship 0 third-party license notices for Go `1.27.4`, 30 `GOOS=darwin` Go modules, and Sparkle `2.10.1` |
| AUD-17 | `#139` | Low | 1 | Follow-up | `NetworkAdapterError.swift:126-133`, `HostSessionArbiter+Handshake.swift:111-116`, `QRScannerAdapter+DualWSS.swift:117-124` | Unauthenticated pre-Noise rejection bytes (`0x85`, `0x87`, `0x8C`) abort multi-route pairing failover |
| AUD-18 | `#140` | Low | 1 | Follow-up | `HostQuicServer.swift:9`, `QuicFraming.swift:417`, `ClientDualWebSocketTransport+Handshake.swift:280` | Shared Noise prologue `"vetro-quic-v1"` lacks cross-transport separation between QUIC and Dual-WSS |
| AUD-19 | `#141` | Low | 1 | Follow-up | `NoiseKeyPair.swift:41-46`, `CipherState.swift:8, 40-54`, `HandshakeState.swift:129-197`, `TransportSession.swift:39-53` | Secret buffers stay unzeroized in `Data`, finalized `HandshakeState` retains secrets, and `TransportSession.init` accepts keyless ciphers |
| AUD-20 | `#142` | Low | 2 | Follow-up | `apps/HostMac/Security/KeychainPeerStore.swift:13-40, 54-121`, `project.yml:225-272` | Release `VetroHost` lacks Data Protection Keychain entitlements, falling back to legacy login Keychain |
| AUD-21 | `#143` | Low | 1, 4 | Follow-up | `HostDualWebSocketServer.swift:287-326`, `HostSessionArbiter+Handshake.swift:274-276`, `SECURITY.md:8` | Pre-auth handshakes lack concurrency caps and pre-auth WebSocket frame size limits |
| AUD-22 | `#144` | Low | 3 | Follow-up | `TailnetNodeRuntime.swift:12-22`, `HostTailnet.swift:223-254`, `TailnetLibraryMapping.swift:142` | Active Tailnet sessions continue across `.awaitingApproval` and live peer tag or online changes |
| AUD-23 | `#145` | Low | 5 | Follow-up | `apps/HostMac/Care/CarePolicy.swift:106-166` | `CarePreviewLedger` lacks a monotonic expiration TTL inside long-lived Sessions |
| AUD-24 | `#146` | Low | 5 | Follow-up | `apps/HostMac/State/HostSessionController+Power.swift:81-104, 216-253` | `handleLockMac` lacks an arbiter-synchronized authority gate matching `handleSleepMac` |
| AUD-25 | `#147` | Low | 5 | Follow-up | `apps/HostMac/Care/CareFiles.swift:151-165, 440-477` | `CareFiles.walkDirectorySize` uses path-based `lstat` instead of descriptor-relative `fstatat` |
| AUD-26 | `#148` | Low | 6 | Follow-up | `project.yml:338-343`, `ThirdPartyNotices.swift:161-439`, `VetroClientApp.swift:24-28, 93-95` | Test-only `ThirdPartyNoticeAudit` strings compile into Release `VetroClient` and `isRunningUnderTests` lacks `#if DEBUG` |
| AUD-27 | `#149` | Low | 2, 4 | Follow-up | `PairingRegistry.swift:82`, `PairingPayload.swift:96-101`, `EndpointProfile.swift:76-86`, `CloudflareAccessWebSignIn.swift:38-55` | Pairing registry TTL lacks monotonic guard and pairing or Cloudflare URI parsers accept duplicate keys or malformed hosts |

### Informational Notes

- `apps/ClientApple/Info.plist:23-24` currently sets `ITSAppUsesNonExemptEncryption = false`. `B06/S3` updates this to `true` with compliance code per `index D27` and `B06 D8`.
- Paired reconnects run `Noise_IK` without PSK per ADR 0001 while pairing runs `Noise_IKpsk2`. Align `SECURITY.md` prose during `#143`.
- Ephemeral self-signed QUIC certificates hardcode expiry `350101000000Z` (`Sources/NetworkAdapters/QuicIdentity.swift:51`). Replace with a dynamic validity window before 2035.

## Acceptance Criteria

- Loopback Dual-WSS probes bypass system proxy XPC, create `URLSession` before probe deadlines, preserve HTTP 401 or 403 errors, and send clean TCP FIN. Repeated `ClientCloudflareSettingsTests` runs pass with 0 failures, 0 sleeps, and 0 retries [criterion:CF-FLAKE-1].
- Protocol version 11 rejects version 10 `hello`, `welcome`, and handshake readiness tags with `unsupportedProtocolVersion(10)` and rejects truncated or trailing-byte version 11 frames [criterion:PROTO-V11-1].
- `ControlMessage.hello` and `ControlMessage.welcome` round-trip known and unknown `ProtocolFeatureSet` bits, and `ProtocolFeatureSet.negotiateFeatures` obeys intersection laws. `SessionStateMachine` negotiates features once per Session, clears them on close or revocation, and wires them across Host, Client, and failover [criterion:PROTO-FEAT-1].
- The internal security audit covers all 6 surfaces, cites `REVOKE-1`, and passes STE with 0 deny findings. It records a release-gate verdict and files one severity-tagged GitHub issue per concrete finding (`#123` to `#149`) [criterion:B06-AUDIT-1].

## Controls

| Criterion | Control | Test File | Test |
|---|---|---|---|
| CF-FLAKE-1 | `cf-loopback-probe-hardening` | `Tests/NetworkAdaptersTests/DualWebSocketProbeHardeningTests.swift` | "Loopback Dual-WSS probe bypasses proxy XPC, sends clean TCP FIN, and preserves HTTP auth errors" |
| PROTO-V11-1 | `proto-v11-version-gate` | `Tests/CoreProtocolTests/ProtocolFeatureNegotiationTests.swift` | "Protocol v11 rejects v10 wire frames and malformed v11 feature payloads" |
| PROTO-V11-1 | `proto-v11-handshake-gate` | `Tests/NetworkAdaptersTests/ProtocolVersion11HandshakeTests.swift` | "HandshakeConfirmation rejects v10 readiness tags and accepts v11 tags" |
| PROTO-FEAT-1 | `proto-feature-roundtrip` | `Tests/CoreProtocolTests/ProtocolFeatureNegotiationTests.swift` | "Hello and Welcome round-trip known and unknown future feature bits" |
| PROTO-FEAT-1 | `proto-feature-negotiation` | `Tests/CoreProtocolTests/ProtocolFeatureNegotiationTests.swift` | "ProtocolFeatureSet.negotiateFeatures satisfies intersection laws" |
| PROTO-FEAT-1 | `proto-arbiter-feature-negotiation` | `Tests/NetworkAdaptersTests/ProtocolVersion11HandshakeTests.swift` | "HostSessionArbiter intersects local and peer features over loopback QUIC" |
| B06-AUDIT-1 | `revoke-waits-for-pairing-save` | `Tests/NetworkAdaptersTests/PairingRevokeRaceTests.swift` | "Revoke waits for a held pairing save and its rollback before returning" |

## Formal Model

- `formal/HostSession.tla` models Host pairing ticket issuance, single-use consumption, paired peer authorization (`ActivePeerIsAuthorized`), Session holds (`NoHoldWithoutActiveSession`), and revocation.
- Audit findings `#124` (`REVOKE-1` active lane stall and store fail-open) and `#130` (superseded QR ticket invalidation) document code divergences from `formal/HostSession.tla`.
