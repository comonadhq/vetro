# 0011. CoreProtocol upgrades to version 4 and reserves wire numbers for v1.0 features

Status: Accepted
Date: 2026-12-06
Ticket: #55, #59
Supersedes: none
Amends: 0009
Amended by: 0012, 0013

## Context

ADR 0009 D1 raised `CoreProtocol` to `protocolVersion = 3` and added `ControlMessage` tag 17. `SystemAction` has 5 values at raw values 1 to 5, and `InputEvent.decode` throws `valueOutOfRange` on any other value.

Before v1.0, six wire sessions add new system actions, scroll phases, content zoom, and control messages across parallel blocks (`B05`, `B12`, `B14`, `B15`, and `B16`). Two sessions that pick the same raw value or tag break each other on rebase.

B15/S1 needs three new `SystemAction` values for App Exposé, Show Desktop, and Apps. A version 3 Host throws `valueOutOfRange` on values 6 to 8 after the Session starts, which gives the user no actionable reason.

## Decisions

### D1. B15/S1 adds SystemAction raw values 6 to 8 and raises the protocol version from 3 to 4

`SystemAction` adds `appExpose = 6`, `showDesktop = 7`, and `showApps = 8`. `appSwitcher` stays at raw value 5 for Command-Tab on the keyboard function row.

`ControlMessage.currentProtocolVersion` moves from 3 to 4. Live QUIC and Dual-WSS connections check `currentProtocolVersion` in the Noise readiness tag (`HandshakeConfirmation`), before `hello` or `welcome`. Host `hello` and Client `welcome` also keep the exact match rule for version numbers. A version 3 peer fails with `unsupportedProtocolVersion(3)` and shows the update message.

The Host maps `appExpose` to Control-Down (scancode 125) and `showDesktop` to F11 (scancode 103) inside `SystemShortcutTable`. For `showApps`, `InputEngine` opens the macOS Apps launcher through the `InputEngine` gate, so view-only, forced view-only, and pre-handshake states inject 0 actions.

### D2. Each M3 wire session uses reserved wire numbers and takes the next free protocol version

Every wire session before v1.0 reserves disjoint numbers now, and takes the next free `currentProtocolVersion` when it merges. Each later wire session of M3 records its new version and wire changes in a dated amend block in this ADR.

Reserved wire numbers for M3 and M4 (`index D20`):

- `SystemAction` raw values 6 to 8: B15/S1 (`appExpose`, `showDesktop`, `showApps`).
- `SystemAction` raw values 9 to 24: B12/S3 (media, brightness, and volume keys).
- `InputEvent` tag 7: B15/S2 (content zoom with phase and magnification delta).
- `ControlMessage` tags 18 to 27: B05/S2 and B05/S3.
- `ControlMessage` tags 28 to 32: B14/S1.
- `ControlMessage` tags 33 to 39: B14/S2.
- `ControlMessage` tag 40: B16/S1.
- `ControlMessage` tags 41 and up: M4.

> Amended 2026-12-06: B15/S2 raises `ControlMessage.currentProtocolVersion` from 4 to 5. `InputEvent.scroll` appends a `ScrollPhase` byte (`0...5`) and a `ScrollMomentumPhase` byte (`0...3`) and rejects active and momentum phases together. `InputEvent` adds tag 7 (`contentZoom`) with `ContentZoomPhase` (`1...4`) and a finite `Float` magnification delta. Version 4 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(4)`.

> Amended 2026-12-07: B12/S3 raises `ControlMessage.currentProtocolVersion` from 5 to 6. `SystemAction` adds 8 hardware keys at raw values 9 to 16 (`brightnessDown`, `brightnessUp`, `mediaPrevious`, `mediaPlayPause`, `mediaNext`, `volumeMute`, `volumeDown`, `volumeUp`). Raw values 0 and 17 fail with `valueOutOfRange`. Version 5 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(5)`.

> Amended 2026-12-08: B05/S2 raises `ControlMessage.currentProtocolVersion` from 6 to 7. `ControlMessage` adds tags 18 to 21 (`clientActivity`, `setAudioEnabled`, `audioState`, `fileTransfer`). `ChannelKind.bulk` carries Client-to-Host `BulkFrame` messages (`offer`, `chunk`, `complete`, `cancel`), and `SessionAction.acceptMedia` replaces `acceptMediaFrame` through `MediaFrameDecoder`. Tags 22 to 27 stay reserved for B05/S3. Version 6 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(6)`.

> Amended 2026-12-08: B05/S3 raises `ControlMessage.currentProtocolVersion` from 7 to 8. `ControlMessage` replaces tag 9 (`clipboardText`) with `clipboardFromHost(generation, revision, text)` with no second clipboard path and allocates reserved tags 22 to 25 (`setClipboardSync(enabled, generation)`, `clipboardPush`, `clipboardPushResult`, `frontmostApp`). `frontmostApp` carries only `FrontmostAppBundleID?` up to 256 UTF-8 bytes and no window title. Version 7 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(7)`.

> Amended 2026-12-08: B14/S1 raises `ControlMessage.currentProtocolVersion` from 8 to 9. `ControlMessage` replaces free-text `revokeSession(reason:)` at tag 10 with typed `RevokeSessionReason` (`1...5`: `peerRevoked`, `hostSleeping`, `hostStopped`, `sessionPreempted`, `policyDenied`) carrying zero free text, and allocates reserved tags 28 to 32 (`lockMac`, `sleepMac`, `powerActionResult`, `setResourceWatch`, `resourceSnapshot`). `SessionStateMachine` enforces Client-to-Host vs Host-to-Client direction and post-negotiation (`hasExchangedHello`) gating on tags 28 to 32. Version 8 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(8)`.

> Amended 2026-12-08: B14/S2 raises `ControlMessage.currentProtocolVersion` from 9 to 10. `ControlMessage` allocates reserved tags 33 to 39 (`listCareApps`, `careAppList`, `requestCarePreview`, `carePreview`, `confirmCarePreview`, `cancelCarePreview`, `careActionResult`) with a 60 KiB wire cap on care messages (`CareWireLimits.maxPayloadBytes`) inside `ControlMessage+CareCodec.swift`. `SessionStateMachine` enforces Client-to-Host vs Host-to-Client direction and post-negotiation (`hasExchangedHello`) gating on tags 33 to 39. Version 9 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(9)`.

> Amended 2026-12-10: B06/S1 raises `ControlMessage.currentProtocolVersion` from 10 to 11. `ControlMessage.hello` carries `HelloPayload`, and `ControlMessage.welcome` carries `WelcomePayload`. Both payloads append an 8-byte big-endian `ProtocolFeatureSet` bitmask (`UInt64`, bits 0 to 8 for `v1Baseline`, bits 9 to 63 preserved for future features). `SessionStateMachine` computes `negotiatedFeatures` once per Session through `ProtocolFeatureSet.negotiateFeatures` and rejects a second `hello` or `welcome` in the same Session. Version 10 peers fail at handshake readiness and `hello` or `welcome` with `unsupportedProtocolVersion(10)`.

> Amended 2026-12-14: Issue `#187` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 9 (`hostRemoteUpdate`). `v1Baseline` includes bit 9, and older protocol 11 peers stay interoperable without it. `ControlMessage` allocates tags 41 to 44 (`checkHostUpdate`, `hostUpdateStatus`, `installHostUpdate`, `cancelHostUpdate`) inside `ControlMessage+HostUpdateCodec.swift`. Those messages bound version, build, progress, and release notes, and accept zero URLs from the Client. `RevokeSessionReason` adds raw value 6 (`hostUpdating`). The Host sends `.hostUpdating` only when `negotiatedFeatures` contains `.hostRemoteUpdate`, and falls back to `.hostStopped` otherwise. `SessionStateMachine` checks direction, post-`hello` or `welcome` negotiation, and negotiated `.hostRemoteUpdate` on tags 41 to 44.

> Amended 2026-12-18: `B08/S2` (`#169`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 10 (`shortNoisePowerAction`) inside `v1Baseline`. ADR 0012 defines `HandshakeWireMode.powerAction` (`0x04`) for single-shot authenticated `Noise_IK` Lock and Sleep connections using domain-separated confirmation tags `vetro-power-confirm-v1` and `vetro-power-ready-v11` with 0 new `ControlMessage` tags. Older protocol 11 peers remain interoperable on full Sessions without bit 10 and reject mode `0x04` cleanly.

> Amended 2026-12-20: `B18/S1` (`#103`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 11 (`wakeOnLAN`) inside `v1Baseline`. `ControlMessage` allocates tag 45 (`hostWakeInfo(HostWakeInfo)`) inside `ControlMessage+WakeCodec.swift`. Tag 45 holds 1 to 4 unique unicast 6-byte LAN MAC addresses and rejects all-zero, broadcast, multicast, or duplicate entries. `SessionStateMachine` enforces Host-to-Client direction, post-`welcome` negotiation, and negotiated `.wakeOnLAN` on tag 45, so older protocol 11 peers remain interoperable without bit 11. `PairingPayload` v2 adds an optional `mac` query parameter with up to 4 comma-separated unicast MAC addresses in lowercase hex. Older Clients ignore that query parameter safely.

> Amended 2026-12-20: `B18/S4` (`#63`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 12 (`biometricLockScreenUnlock`) inside `v1Baseline`. `ControlMessage` allocates tags 46 to 50 (`hostLockState`, `requestUnlockChallenge`, `unlockChallenge`, `submitUnlockApproval`, `unlockResult`) inside `ControlMessage+UnlockCodec.swift` with 0 password bytes. `SessionStateMachine` enforces direction, post-`hello` or `welcome` negotiation, and negotiated `.biometricLockScreenUnlock` on tags 46 to 50. ADR 0013 records the opt-in security boundary and threat model.

> Amended 2026-12-23: `B20/S1` (`#237`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 13 (`inputBlockReasons`) inside `v1Baseline`. `ControlMessage` allocates tag 51 (`inputBlock(InputBlockReason?)`) with 1 reason byte. Byte 0 means that the Host accepts input. Bytes 1 to 5 are `viewOnly`, `accessibilityMissing`, `screenRecordingMissing`, `screenLocked` and `passwordField`, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` enforces Host-to-Client direction, post-`welcome` negotiation, and negotiated `.inputBlockReasons`. The Host sends the message only when the reason changes, so an open password field costs 1 message and 0 polls.

> Amended 2026-12-24: `#216` adds byte 6 (`sharingStopped`) to tag 51. A person stopped sharing on the Mac. No public release has tag 51, so bit 13 covers bytes 1 to 6.

> Amended 2026-12-24: `B23/S1` (`#251`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 14 (`menuCommands`) inside `v1Baseline`. `ControlMessage` allocates tags 52 to 55 in `ControlMessage+MenuCommandCodec.swift`. Tag 52 (`searchMenuCommands`) carries a request ID and 1 to 128 bytes of text. Tag 53 (`menuSearchAnswer`) carries at most 20 matches of one app, or a typed reason. Tag 54 (`runMenuCommand`) carries the surface revision of a key press, the app and the full menu path. Tag 55 (`menuRunResult`) carries one typed result. A title has at most 256 bytes and no control character, and a path has 2 to 6 titles. `SessionStateMachine` checks the direction, the negotiation and bit 14.

> Amended 2026-12-24: `#238` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 22 (`quitReason`) inside `v1Baseline`. `RevokeSessionReason` adds raw value 7 (`hostQuit`) on tag 10. The Host sends it when Vetro for Mac quits, and it sends `hostStopped` to a peer without bit 22. `SessionStateMachine` accepts `hostQuit` only after `hello` and `welcome`, and only with bit 22.

> Amended 2026-12-24: `#237` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 23 (`macCursorChoice`) inside `v1Baseline`. `ControlMessage` allocates tag 88 (`setMacCursorShown`) with 1 byte. Byte 0 takes the Mac cursor out of the picture, byte 1 puts it in, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` accepts it only on the Host, after `hello`, and only with bit 23. With bit 23, the Host starts each Session with no cursor and waits for the choice. Without bit 23, the cursor stays in the picture.

> Amended 2026-12-24: `B20/S5` (`#242`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 32 (`onlyThisDisplay`) inside `v1Baseline`. The Host removes the bit from its offer while the function is off. `ControlMessage` allocates tags 89 and 90 in `ControlMessage+OnlyThisDisplayCodec.swift`. Tag 89 (`setOnlyThisDisplay`) carries a request ID and one Bool from the Client. Tag 90 (`onlyThisDisplayState`) carries one Bool from the Host. `SessionStateMachine` checks the direction, the negotiation and bit 32.

> Amended 2026-12-24: `B20/S4` (`#160`, `#253`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 15 (`textEntry`) inside `v1Baseline`. `InputEvent` adds tag 8 (`typedText`) with at most 4096 bytes. It keeps line breaks, and the Host removes each other control character. `dictatedText` still has no line breaks. `ControlMessage` allocates tag 56 (`textFocus(TextFocus?)`) in `ControlMessage+TextFocusCodec.swift`. It carries a field number and one bit for a field with one line. An optional place of the text cursor has 4 edges from 0 to 1 and the surface revision. The message holds no text, no name and no length. `SessionStateMachine` checks Host-to-Client direction, the negotiation and bit 15 on tag 56. The Client sends tag 8 only when the Host agreed on bit 15.

> Amended 2026-12-25: `B20/S4` (`#160`) changes `InputEvent` tag 8 (`typedText`) before its first release. A delete count of 2 bytes comes before the text. It is from 0 to 1024. A higher count fails with `valueOutOfRange`, and so does an empty text with a count of 0. The Host checks one time if it accepts input. Then it posts the Delete presses and the text. `ControlMessage` tag 56 (`textFocus`) gets one bit for selected text after the bit for one line. The protocol version and bit 15 stay.

> Amended 2026-12-25: `#285` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 24 (`newAddresses`) inside `v1Baseline`. `ControlMessage` allocates tag 96 (`hostAddresses`) in `ControlMessage+HostAddressCodec.swift`. It carries 1 byte of paused kinds and an optional Tailscale node with its account. Then it carries at most 8 addresses of 256 bytes. Bits 0 to 2 of the kinds are local network, Tailscale and tunnel, and any other bit fails with `valueOutOfRange`. `SessionStateMachine` accepts the message only on the Client, after `welcome`, and only with bit 24. ADR 0019 holds the meaning of a pause.

> Amended 2026-12-25: `#260` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 38 (`touchContent`). `ControlMessage` allocates tags 160 to 162 in `TouchMessage.swift`. Tag 160 (`kindQuestion`) carries a number, a surface revision and one point from the Client. Tag 161 (`kindAnswer`) carries the number and 1 byte of `PointKind` from the Host. Tag 162 (`newClick`) carries nothing and makes the next press a first click. A number 0, a surface 0, a point outside 0 to 1 or a kind above 5 fails with `valueOutOfRange`. Tag 163 stays reserved. `SessionStateMachine` checks the direction, the negotiation and bit 38.

> Amended 2026-12-25: `#164` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 33 (`mouseSideButtons`) inside `v1Baseline`. `MouseButton` adds the raw values 3 (`back`) and 4 (`forward`) on `InputEvent` tag 2. Raw value 5 fails with `valueOutOfRange`. `SessionStateMachine` accepts the two values only on the Host and only with bit 33. The Client sends the three older buttons to a Host without the bit.

> Amended 2026-12-25: `#163` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 34 (`simulatorFingers`) inside `v1Baseline`. `InputEvent` adds tag 21 with one Bool and, when it is true, 4 `Float` values in `0...1` for two fingers. `ControlMessage` adds tag 140 with 1 byte for the state of the Simulator. Byte 0 is `notInFront`, 1 is `ready`, 2 is `needsNewerXcode`, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` checks the direction, the negotiation and bit 34. Tags 21 to 27 of `InputEvent` are in `DeviceInput`, and tags 140 to 159 of `ControlMessage` are in `DeviceMessage`, behind one case each.

> Amended 2026-12-25: `#165` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 35 (`pencil`) inside `v1Baseline`. `InputEvent` adds tag 22 with a phase byte, a count byte and 14 bytes for each sample. A sample has 2 `Float` values in `0...1`, then the pressure, the altitude and the azimuth as `UInt16`. Phases 1 to 6 are `hover`, `down`, `move`, `up`, `cancel` and `leave`. A hover has 1 sample, `cancel` and `leave` have 0, and the others have 1 to 32. Any other count or phase fails with `valueOutOfRange`.

> Amended 2026-12-25: `#247` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 36 (`gamepad`) inside `v1Baseline`. `InputEvent` adds tag 23 for the mouse of a game. Its kind byte is 1 for a turn with 2 `Int16` deltas, or 2 for a mouse button with a button byte and a `Bool`. Tag 24 has the full state of a gamepad in 12 bytes. First come 4 `Int16` axes in `-32767...32767`, and up is positive. Then come 2 trigger bytes and a `UInt16` with 14 button bits. Any other kind, button or value fails with `valueOutOfRange`. No Client sends tag 24 yet, because it waits for the probe of `#106`.

> Amended 2026-12-25: `#248` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 37 (`microphone`) outside `v1Baseline`. A side offers it only with a real device or capture, and no product has one yet (ADR 0029). `ControlMessage` adds tag 141 from the Host with a `UInt32` number, a `Bool` that ends the consent and a count byte of 0 to 8. Then comes a `UInt32` id and a name of 0 to 96 bytes for each app. Tag 142 from the Client has a `Bool` and the `UInt32` number that it answers. With the bit, the Host takes an `AudioFramePacket` from the Client in the audio lane.

> Amended 2026-12-25: `#247` adds `ControlMessage` tag 143 (`holding`) from the Client with one `Bool`, on protocol version 11 and with bit 36 (`gamepad`). The Client sends `true` before the first held input and `false` after the last lift. Between them, it sends a `ping` each 0.5 seconds. After 2 seconds with no message in that time, the Host lifts all held inputs and keeps the Session. It then sends tag 144 (`letGo`) with no value, and the Client ends its own hold. After 4 pings with no `pong`, the Client ends its hold without tag 144. The two messages have no own bit, because bit 36 and they ship in the same version.

## Domain and effects

Terms. Host, Client, Session

```domain
context Protocol
agg  ControlSession @ Sources/CoreProtocol/SessionStateMachine.swift: SessionStateMachine
inv  PR1 ControlSession: hello and welcome accept only ControlMessage.currentProtocolVersion
inv  PR2 ControlSession: InputEvent decodes SystemAction raw values 1 to 8 and rejects 0 and 9
inv  PR3 ControlSession: system actions inject no events when input is blocked
step decodeInputEvent : Data -> Eff<never, ProtocolError, InputEvent>
law  L1 PR1 a hello or welcome of version 3 fails with unsupportedProtocolVersion  check: tsc
law  L2 PR2 all eight SystemAction values round-trip and raw values 0 and 9 fail with valueOutOfRange  check: tsc
law  L3 PR3 no system action injects while view-only, forced view-only, or pre-handshake  check: tla HostInputSafety.NoInjectionWhenBlocked
rung R4
```

## Consequences

- A version 3 Host or Client cannot start a Session with a version 4 peer. Beta users update both apps together before v1.0.
- An older peer fails at `hello` with the update line, not with `valueOutOfRange` on the first swipe.
- Parallel wire branches of M3 never collide on `SystemAction` raw values, `InputEvent` tags, or `ControlMessage` tags.
- Later wire sessions of M3 append a dated amend block here instead of one new ADR for each protocol version.

## Alternatives considered

- Create one new ADR for each protocol version bump across B15, B12, B05, B14, and B16. Rejected because six short ADRs split the reservation table across six files.
- Add feature negotiation to `hello` and `welcome` in B15/S1. Rejected because beta apps before v1.0 update together, and B05 D3 rejected dual protocol grammar before the B06/S1 audit.
- Remap `appSwitcher` (raw value 5) to Control-Down. Rejected because the function row of the keyboard uses raw value 5 for Command-Tab (`B15 D2`).
