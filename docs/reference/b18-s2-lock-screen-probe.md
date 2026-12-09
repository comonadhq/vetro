# B18/S2 macOS 26 and 27 Lock Screen Feasibility Probe

This document records the measured `B18/S2` probe findings for issue `#63` on macOS 27.2.1.
The probe stores 0 passwords, locks 0 screens automatically, and keeps `AGENTS.md` and `SECURITY.md` intact (owner calls `1A` and `2A`).
The plan in `docs/plans/vetro-v1/B18.md` holds the block decisions and open questions.

## Environment and probe method

- [criterion:PROBE-LOCK-1] `./scripts/probe-lock-screen.sh` compiles with Swift 6 `-warnings-as-errors` and 0 `as!` or `try!`. Default mode runs read-only with 0 locks and 0 passwords and refuses unguarded `--post-single-a-when-locked`. It captures at least 1 complete `ScreenCaptureKit` image frame and reports Secure Input, `-34018`, and virtual HID `nil` controls.
- Measured host OS. macOS `27.2.1` (Build `26B131`).
- Measured toolchain. Xcode `27.2` (Build `27B52`), `MacOSX27.2.sdk`, Swift 6 with `-warnings-as-errors`.
- Probe command. `./scripts/probe-lock-screen.sh` (read-only default mode, 0 screen locks, 0 posted keystrokes, 0 stored secrets).
- Positive controls ran for `IsSecureEventInputEnabled()` and `ScreenCaptureKit` capture on the unlocked desktop.
- Negative controls ran for unentitled Data Protection Keychain (`kSecUseDataProtectionKeychain`) and unentitled virtual HID (`CoreHID.HIDVirtualDevice` and `IOHIDUserDeviceCreateWithProperties`).

## Session reachability, lock state, and Secure Event Input

### SDK and codebase facts

- `CoreGraphics/Headers/CGSession.h` declares `CGSessionCopyCurrentDictionary()` and public keys `kCGSessionUserIDKey`, `kCGSessionUserNameKey`, `kCGSessionConsoleSetKey`, `kCGSessionOnConsoleKey`, and `kCGSessionLoginDoneKey`.
- `CGSSessionScreenIsLocked` is an undocumented dictionary key that `SystemHostPowerControlPort.isScreenLocked()` already reads (`apps/HostMac/Power/HostPowerControl.swift`).
- `Carbon/Frameworks/HIToolbox.framework/Headers/CarbonEventsCore.h` declares `IsSecureEventInputEnabled()`.
- That API returns `true` when any process holds `EnableSecureEventInput()`, and macOS provides no public API to name that process.

### Measured macOS 27.2.1 output

- Unlocked baseline (`t=1s` to `t=3s`): `CGSessionCopyCurrentDictionary()` returned 11 keys (`kCGSessionOnConsoleKey=true`, `kCGSessionLoginDoneKey=true`, `CGSSessionScreenIsLocked` absent (`false`)). `IsSecureEventInputEnabled()` read `false`.
- `IsSecureEventInputEnabled()` positive control read `baseline=false`, `afterEnable=true(status=0)`, and `afterDisable=false(status=0)`.
- TCC preflight read `AXIsProcessTrusted=true`, `CGPreflightPostEventAccess=true`, `CGPreflightListenEventAccess=true`, and `CGPreflightScreenCaptureAccess=true`.
- Physical Lock Screen run (`t=4s` to `t=7s` and `t=12s` to `t=21s`): `CGSSessionScreenIsLocked` and `IsSecureEventInputEnabled()` both flipped `true` simultaneously. `kCGSessionOnConsoleKey` and `kCGSessionLoginDoneKey` stayed `true` throughout lock.
- Physical unlock transitions (`t=8s` and `t=22s`): both `CGSSessionScreenIsLocked` and `IsSecureEventInputEnabled()` returned `false`.

### Reachability states

- Unlocked or screen-locked user session (`gui/<uid>`). When the owner locks a logged-in Mac, the `Aqua` session stays alive.
- `VetroHost` keeps LAN, Tailscale, and Cloudflare sockets active while the Mac stays awake, and `CGSSessionScreenIsLocked` flips to `true`.
- Logged-out `LoginWindow` or post-reboot pre-login. No `gui/<uid>` `Aqua` session exists, so `VetroHost` (`SMAppService.mainApp`) does not run.
- Cold-boot FileVault. Pre-boot authentication runs before macOS userland starts, and `#63` marks FileVault out of scope.
- Because `IsSecureEventInputEnabled()` is global across processes, any unlock path must gate on `CGSSessionScreenIsLocked == true`, not Secure Event Input alone.

## User-space CGEventPost and ScreenCaptureKit while locked

### User-space CGEventPost into loginwindow

- `CGEventInjector` builds events from `CGEventSource(stateID: .hidSystemState)` and posts to `.cghidEventTap` (`Sources/InputEngine/EventInjector.swift`).
- `VetroHost` runs as an unprivileged `Aqua` app (`LSUIElement: true`) signed with `Developer ID Application` and Hardened Runtime (`project.yml`).
- Physical macOS 27.2.1 (`Build 26B131`) testing falsified the assumption that user-space `CGEventPost` is always blocked at `loginwindow`.
- In Run 2 (`t=3s`, `locked=true`, `secureInput=true`), `postedSingleA=true` delivered 1 bullet dot directly into the Lock Screen password box with 0 entitlements and 0 root helper.
- That test ran from Terminal (inheriting Terminal Accessibility TCC), so Developer-ID Hardened-Runtime `VetroHost.app` still requires one direct confirmation check.
- When the Mac display is turned off while locked (as B14/S1 `lockMac` permits), unlock must first wake the display (`IOPMAssertionDeclareUserActivity`) before typing.

### Opt-in physical confirmation command

Automated tests did not lock the live desktop.
Run this 30-second command on physical macOS 26 or 27 hardware to confirm `loginwindow` behavior directly with 0 stored passwords.

```sh
./scripts/probe-lock-screen.sh --observe-lock 30 --post-single-a-when-locked
```

1. Start the command in Terminal on a Mac with Accessibility and Screen Recording granted.
2. Lock the Mac manually with `Control-Command-Q` within 5 seconds.
3. Wait 5 seconds on the Lock Screen and check whether 0 or 1 bullet dot appears in the password field.
4. Unlock the Mac manually and read the logged `locked`, `secureInput`, `postedSingleA`, and `sck` lines.

The script never presses Return and never stores or sends a password.
Note that Terminal inherits Terminal TCC grants, so any positive result would still require a follow-up check inside signed `VetroHost.app`.

### ScreenCaptureKit while locked

- `ScreenCaptureKit/Headers/SCStream.h` defines `SCFrameStatus` values `complete (0)`, `idle (1)`, `blank (2)`, `suspended (3)`, `started (4)`, and `stopped (5)`.
- `ScreenCaptureKit/Headers/SCError.h` defines `SCStreamErrorNoCaptureSource (-3815)`, `SCStreamErrorSystemStoppedStream (-3821)`, and `SCStreamErrorNotSupported (-3823)`.
- `ScreenCaptureKitSource` drops every sample whose `SCFrameStatus` differs from `.complete` and reports stop errors via delegate callbacks (`Sources/CapturePipeline/ScreenCaptureAdapter.swift`).
- Live unlocked positive control enumerated 2 displays (primary `1800x1169`) and delivered 8 to 9 `complete` frames in 500 ms.
- Physical Run 2 (display on, `t=2s` to `t=28s`): `SCStream` delivered 14 to 16 `complete` frames per second (`err=none`) while `locked=true` and `secureInput=true`.
- Physical Run 1 (display turned off while locked, `t=5s`): `SCStream` emitted `SCFrameStatus.stopped` and terminated with `SCStreamErrorDomain Code=-3815` (`"Failed to find any displays or windows to capture"`).
- After that `-3815` stop (`t=8s` to `t=11s`, `t=22s` to `t=30s`), `SCStream` delivered 0 frames and did not auto-resume on unlock.
- The user or B14/S1 `lockMac` can turn the display off while locked. `#63` must therefore send a Host lock-state message, wake the display (`IOPMAssertionDeclareUserActivity`), and restart `SCStream` after unlock.

## Keychain availability while locked

### Current VetroHost signing and Keychain fallback

- `project.yml` sets `ENABLE_HARDENED_RUNTIME: YES`, `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO`, and 0 `CODE_SIGN_ENTITLEMENTS` on `VetroHost`.
- `scripts/package-host-dmg.sh` signs `VetroHost.app` without an embedded provisioning profile (`Contents/embedded.provisionprofile`).
- `SystemKeychainRecordBackend.processSupportsDataProtectionKeychain()` checks `SecCodeCopySigningInformation` for `com.apple.application-identifier` or `keychain-access-groups` (`apps/HostMac/Security/KeychainPeerStore.swift`).
- Live negative control on macOS 27.2.1 confirmed that `SecItemAdd` with `kSecUseDataProtectionKeychain: true` returns `OSStatus = -34018` (`errSecMissingEntitlement`) without entitlements.
- Today, `VetroHost` therefore stores Host identity and peers in the legacy file-based `~/Library/Keychains/login.keychain-db`.

### Data Protection Keychain versus login.keychain-db

- `Security/Headers/SecItem.h` states that `kSecAttrAccessible` applies on macOS only when `kSecUseDataProtectionKeychain` or `kSecAttrSynchronizable` is true.
- Live read-only `security show-keychain-info ~/Library/Keychains/login.keychain-db` returned `no-timeout` (`lockOnSleep = false`, `useLockInterval = false`).
- On default Macs, `login.keychain-db` stays unlocked across screen lock, but user or MDM hardening (`-l` or `-u`) locks it on sleep or idle.
- When `login.keychain-db` locks, `SecItemCopyMatching` fails or triggers an unreachable prompt while the screen is locked.
- Under the Data Protection Keychain (`SecItem.h` and Apple TN3137), `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` returns `errSecInteractionNotAllowed` (`-25308`) while locked.
- This directly contradicts the `#63` constraint asking for `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` or stricter.
- Reading a Data Protection Keychain secret to unlock a locked Mac requires `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` instead.
- `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` stays readable after first post-boot login until reboot, which weakens rest-while-locked protection compared with `WhenUnlockedThisDeviceOnly`.
- Using Data Protection Keychain on a Developer ID app requires `keychain-access-groups` and an embedded Developer ID provisioning profile (Apple TN3125 and TN3137).

## Sanctioned architectural options and trade-offs

| Option | Mechanism | Entitlements and privileges | Notarization and signing impact | Key trade-offs and risks |
|---|---|---|---|---|
| A. User-space `CGEventPost` plus display wake | Current `CGEventInjector` plus `IOPMAssertionDeclareUserActivity` and `SCStream` restart | Accessibility TCC only; 0 new entitlements, 0 root code | None unless paired with a Developer ID profile (`#106`) for Data Protection Keychain; unprofiled local builds work | Physical Run 2 proved 1 dot at `loginwindow` from Terminal; must confirm inside Developer-ID `VetroHost.app` and with display off; does not run when logged out or on `SecurityAgent` |
| B. Virtual HID (`CoreHID` or `IOHIDUserDevice`) | `CoreHID.HIDVirtualDevice` (`macOS 15+`, `.hidDevice` on `26+`) or `IOHIDUserDeviceCreateWithProperties` | Apple-restricted `com.apple.developer.hid.virtual.device` plus Developer ID provisioning profile; 0 root code | Requires Apple portal request, embedded `.provisionprofile`, and updated DMG signing; unavailable on ad-hoc (`-`) builds | Weeks of discretionary Apple review; AMFI kills unprofiled launches; HID keycodes depend on active `loginwindow` layout; still needs post-grant Lock Screen proof; wider Secure Input blast radius |
| C. Privileged `SMAppService.daemon` plus `LoginWindow` helper | Root `LaunchDaemon` (`Contents/Library/LaunchDaemons/`) plus `LimitLoadToSessionType: LoginWindow` helper | Root daemon plus System Settings Login Items approval; global `LoginWindow` agent outside `SMAppService.agent` user scope | Requires notarization for every daemon build, inside-out helper signing, and `unregister` plus `register` across Sparkle updates; breaks ad-hoc local runs | Introduces persistent root privilege; root cannot directly read per-user Data Protection Keychain; requires strict XPC `audit_token_t` signature pinning |
| D. `AuthorizationPlugin` | `SFAuthorizationPluginView` on `system.login.screensaver` | Root `.pkg` installer into `/Library/Security/SecurityAgentPlugins` and `/etc/authorization` edit | Incompatible with drag-and-drop DMG and Sparkle updates | Avoids password typing, but carries high macOS login lockout risk and enterprise deployment overhead |
| E. Keep 0 stored password (recommended now) | Keep B14 lock/sleep plus B18/S1 Wake-on-LAN; unlock physically or via Apple Watch / Touch ID | 0 new entitlements, 0 root code, 0 stored Mac password | None; preserves v1.0 release date, current DMG signing, and `SECURITY.md` guarantees | Does not solve unattended remote unlock after remote lock |

### Measured SDK facts for Options B and C

- `IOKit/Headers/hidsystem/IOHIDUserDevice.h` states that `IOHIDUserDeviceCreateWithProperties` creates a virtual `IOHIDDevice` in the kernel and requires `com.apple.developer.hid.virtual.device`.
- `CoreHID.swiftinterface` exposes `public actor HIDVirtualDevice` (`@available(macOS 15, *)`) and `nonisolated public var hidDevice: IOKit.IOHIDUserDevice?` (`@available(macOS 26.0, *)`).
- Live negative controls on macOS 27.2.1 returned `nil` for both `CoreHID.HIDVirtualDevice(properties:)` and `IOHIDUserDeviceCreateWithProperties` even with Accessibility and PostEvent TCC granted.
- `ServiceManagement/Headers/SMAppService.h` states that apps containing `LaunchDaemons` must be notarized and must re-register after plist or executable updates.
- `launchd.plist(5)` restricts `LimitLoadToSessionType` to agents because system daemons have no GUI session.
- Apple's `/System/Library/LaunchAgents/com.apple.screensharing.agent.plist` on macOS 27.2.1 sets `LimitLoadToSessionType` to `["Aqua", "LoginWindow"]`, which runs as a system-wide LaunchAgent rather than a per-user `SMAppService.agent` in `gui/<uid>`.

## Developer-ID notarization and Hardened Runtime impact

- Current release pipeline (`scripts/package-host-dmg.sh`, `docs/reference/host-dmg-release.md`). Signs `Sparkle.framework` inside-out and signs `VetroHost.app` with `codesign --force --options runtime --timestamp`, with no entitlements preserved on the app bundle and no provisioning profile.
- Impact of Option B (virtual HID and Data Protection Keychain).
  - Add a `VetroHost.entitlements` file declaring `com.apple.developer.hid.virtual.device`, `com.apple.application-identifier`, and `keychain-access-groups`.
  - Generate and store a Developer ID provisioning profile in CI secrets and embed it at `VetroHost.app/Contents/embedded.provisionprofile`.
  - Change `scripts/package-host-dmg.sh` line 182 so final app signing preserves or applies the entitlements with Hardened Runtime intact.
  - Keep virtual HID and `#63` off when a build has no embedded provisioning profile. Update `docs/self-building.md` in `B18/S3` if signing steps change.
- Impact of Option C (`SMAppService.daemon`).
  - Add Hardened Runtime inside-out signing for every binary under `Contents/Library/LaunchDaemons/` and `Contents/Library/LaunchAgents/` before signing `VetroHost.app`.
  - Notarize every test and release archive that registers `SMAppService.daemon`, because macOS requires notarization for bundled daemons.
  - Coordinate Sparkle updates with `SMAppService.unregister` and `register`, plus System Settings Login Items re-approval handling.

## Threat model for issue #63

Any future ADR for `#63` must document these four issue threats plus four macOS-specific risks identified by this probe.

1. Stolen phone, locked. iPhone approval must evaluate `LAContext` with `.deviceOwnerAuthenticationWithBiometrics` and zero reuse window, never passcode fallback. A locked phone cannot produce a biometric approval, so the Host types nothing.
2. Stolen phone, already unlocked at theft. Unlock requires a fresh Face ID or Touch ID prompt separate from `FaceIDLockController`. If the thief passes biometrics, access lasts until the owner disables `#63` on the Mac or revokes that iPhone pairing. Both actions erase the stored Keychain secret immediately and record the event in `HostAuditLog`.
3. Compromised pairing (copied Client static X25519 key). Biometric evaluation runs locally on the iPhone. The Host cannot check whether Face ID or Touch ID ran on an attacker device with a copied key. The ADR must state this limit plainly. Controls are explicit Host opt-in, instant revocation and disable erasure, refusal in view-only or unlocked states, unlock rate limiting, and `HostAuditLog`.
4. Replay. `Noise_IKpsk2` blocks transport packet replay with 64-bit monotonic counters. `#63` must also bind each approval to a Host-issued, single-use, short-TTL challenge nonce tied to `sessionID` and `peerPublicKey`. Replaying an earlier approval across retries or reconnects fails and writes a refusal entry.
5. Secret readable while locked. Using `AfterFirstUnlockThisDeviceOnly` instead of `WhenUnlockedThisDeviceOnly` lets `VetroHost` or its access group read the password while locked after first boot.
6. Local XPC escalation (Option C). Any privileged helper must validate caller `audit_token_t` code signatures against Team ID `2NXKTJVY86` and `uk.co.comonad.vetro.host` so local unprivileged processes cannot request unlock.
7. Virtual HID reach and layout mismatch (Option B). A kernel virtual HID keyboard can inject into Secure Input fields if misrouted. The Host must create it only when `CGSSessionScreenIsLocked == true`, release all keys, and cancel it immediately. USB HID usage codes also depend on the active `loginwindow` layout, so non-ASCII or mismatched layouts risk wrong keystrokes and login throttling.
8. Audit log hygiene. Every unlock attempt (allowed, refused, replayed, or failed) writes device name, SHA-256 peer fingerprint, timestamp, and result to `HostAuditLog` (`apps/HostMac/Care/HostAuditLog.swift`) with 0 password bytes.

## Recommendation after physical probe results

- Physical Run 2 proved that user-space `CGEventPost` delivers 1 bullet dot to macOS 27.2.1 `loginwindow` with 0 entitlements and 0 root code.
- Physical Run 1 proved that turning the display off while locked stops `SCStream` with `-3815` and prevents auto-resume.
- `#63` therefore does not need `SMAppService.daemon` or `com.apple.developer.hid.virtual.device` to type at `loginwindow`, if Developer-ID `VetroHost.app` confirms the same 1-dot behavior after display wake (`IOPMAssertionDeclareUserActivity`).
- Issue `#106` remains the track for Developer ID profile packaging (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` Data Protection Keychain) and Apple Virtual HID tests on `SecurityAgent`.
- Keep `AGENTS.md`, `SECURITY.md`, and `D21` unchanged until the owner chooses M4 or M3 for user-space `#63`.
