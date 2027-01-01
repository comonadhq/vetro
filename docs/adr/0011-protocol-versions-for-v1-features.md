# 0011. CoreProtocol upgrades to version 4 and reserves wire numbers for v1.0 features

Status: Accepted
Date: 2026-12-06
Ticket: #55, #59
Supersedes: none
Amends: 0009
Amended by: 0012, 0013, 0020, 0021, 0022, 0023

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

> Amended 2026-12-24: `B21/S3` (`#244`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 16 (`groupedCleanup`) inside `v1Baseline`. `ControlMessage` allocates tag 60 (`cleanup`) and tag 61 (`openApps`). Each tag holds one family of messages, and the next byte gives the kind. Tag 60 has kinds 1 to 8: `scan`, `scanEvent`, `clean`, `progress`, `result`, `stop`, `cancel` and `refused`. The Host sends one `scanEvent` for each finished group, with at most 500 items and 60 KiB. `clean` names each item by its group and its place in the list of the newest scan. Tag 61 has kinds 1 to 5: `list`, `apps`, `quit`, `quitResult` and `refused`. `SessionStateMachine` checks the direction of each kind, the negotiation and bit 16. `CareDenialReason` adds bytes 16 to 18 (`inUse`, `inCloud`, `interrupted`), and only tag 60 carries them. The flat cleanup list goes away: tags 36, 37 and 38 hold only the removal of an app. Their kind byte stays 2, and kind 1 fails with `valueOutOfRange`. Tag 35 still takes target 1, so a Host refuses an older Client and keeps its Session.

> Amended 2026-12-25: `B20/S4` (`#160`) changes `InputEvent` tag 8 (`typedText`) before its first release. A delete count of 2 bytes comes before the text. It is from 0 to 1024. A higher count fails with `valueOutOfRange`, and so does an empty text with a count of 0. The Host checks one time if it accepts input. Then it posts the Delete presses and the text. `ControlMessage` tag 56 (`textFocus`) gets one bit for selected text after the bit for one line. The protocol version and bit 15 stay.

> Amended 2026-12-25: `#285` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 24 (`newAddresses`) inside `v1Baseline`. `ControlMessage` allocates tag 96 (`hostAddresses`) in `ControlMessage+HostAddressCodec.swift`. It carries 1 byte of paused kinds and an optional Tailscale node with its account. Then it carries at most 8 addresses of 256 bytes. Bits 0 to 2 of the kinds are local network, Tailscale and tunnel, and any other bit fails with `valueOutOfRange`. `SessionStateMachine` accepts the message only on the Client, after `welcome`, and only with bit 24. ADR 0019 holds the meaning of a pause.

> Amended 2026-12-24: `B21/S3` (`#243`) stays on protocol version 11 and allocates tag 62 (`hostStatus`). The next byte gives the kind: 1 is `ask`, 2 is `reading` with the fields of tag 32, and 3 is `notReady`. The tag exists only on the short connection with mode `0x05` (`ADR 0012`, amended 2026-12-24), so it needs no feature bit, and `SessionStateMachine` refuses it in each direction.

> Amended 2026-12-24: `B20/S16` (`#250`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 17 (`windowArrangement`) inside `v1Baseline`. `ControlMessage` allocates tag 63 (`windows`), and the next byte gives the kind. Kind 1 (`list`) asks for the windows. Kind 2 (`listed`) carries an input block reason or the list. The list has a revision, the active One or Two and at most 64 windows from front to back. Each window has its display ID. Kind 3 (`arrange`) carries the display ID and 1 for one window, 2 for two different windows or 3 for Bring Here. Kind 4 (`arranged`) carries `done`, a refusal with its window ID, `displayGone` or an input block reason. `SessionStateMachine` checks the direction of each kind, the negotiation and bit 17. Tags 13 and 14 stay for older apps, and both lists share one revision.

> Amended 2026-12-24: `B22/S1` (`#255`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 18 (`clipboardImages`) inside `v1Baseline`. `BulkFrame` allocates tag 5 (`imageOffer`). It carries the transfer ID, the clipboard generation and revision of a copy from the Mac, the type, the width, the height, the size and the digest. An offer from the phone has no generation. The chunks, `complete` and `cancel` keep their tags. With bit 18, a Host also sends bulk frames, but never a file offer. `ControlMessage` allocates tag 64 (`clipboard`), and the next byte gives the kind. Kind 1 (`imageStatus`) carries a transfer status from the phone to the Mac. Kind 2 (`notice`) carries a clipboard revision and the reason why a copy does not come. `SessionStateMachine` checks the direction, the negotiation and bit 18. Photos (`#162`) use the file offer and need no new number.

> Amended 2026-12-25: `B22/S1` (`#162`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 19 (`largeFiles`) inside `v1Baseline`. A file offer has 2 GB (2,147,483,648 bytes) at most with bit 19, and 100 MB without it. `ControlMessage` tag 21 (`fileTransfer`) adds kind 4 (`needsSpace`). It carries the transfer ID and the number of bytes that are missing on the disk of the Mac, and it needs bit 19. Without bit 19, a Host sends the failure `storage` in its place. For a locked Mac, the file failure 10 (`screenLocked`) and the result 4 (`screenLocked`) of tag 24 need bit 19 too, and an older Client gets `viewOnly`. `SessionStateMachine` checks the size of the offer and bit 19.

> Amended 2026-12-24: `B21/S3` (`#244`) stays on protocol version 11. In `ControlMessage` tag 60, the kind `progress` has one more byte after the request ID. It names the group that the Host cleans now. No release has the older form.

> Amended 2026-12-25: `B21/S3` (`#244`) stays on protocol version 11. `CareDenialReason` adds byte 19 (`holdsPrograms`), and only tag 60 carries it. No public release has tag 60, so bit 16 covers bytes 16 to 19.

> Amended 2026-12-25: `B21/S3` (`#244`) stays on protocol version 11. In `ControlMessage` tag 60, each item of a `scanEvent` has 8 more bytes after its change date. They hold a fingerprint of the size, the change date and the file number. A Client keeps a choice of a personal item only while the fingerprint is the same. No release has the older form.

> Amended 2026-12-25: `B22/S4` (`#167`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 20 (`blackScreens`) inside `v1Baseline`. The Host removes the bit from its offer while the function is off. `ControlMessage` allocates tag 65 (`blackScreens`), and the next byte gives the kind. Kind 1 (`set`) carries a request ID and one Bool from the Client. Kind 2 (`state`) carries one Bool from the Host. Kind 3 (`refused`) carries the request ID and a reason from the Host. The reason bytes 1 to 4 are `noControl`, `sharingStopped`, `noScreen` and `screensStillShow`, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` checks the direction of each kind, the negotiation and bit 20.

> Amended 2026-12-25: `#260` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 38 (`touchContent`). `ControlMessage` allocates tags 160 to 162 in `TouchMessage.swift`. Tag 160 (`kindQuestion`) carries a number, a surface revision and one point from the Client. Tag 161 (`kindAnswer`) carries the number and 1 byte of `PointKind` from the Host. Tag 162 (`newClick`) carries nothing and makes the next press a first click. A number 0, a surface 0, a point outside 0 to 1 or a kind above 5 fails with `valueOutOfRange`. Tag 163 stays reserved. `SessionStateMachine` checks the direction, the negotiation and bit 38.

> Amended 2026-12-24: `#246` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 26 (`approvals`) inside `v1Baseline`. `ControlMessage` allocates tags 100 to 102 in `ControlMessage+ApprovalCodec.swift`. Tag 100 (`approvalRequest`) carries a request ID, 32 random bytes, 1 to 120 seconds and a subject. Subject byte 1 is the test. Tag 101 (`approvalAnswer`) carries the request ID, the same 32 bytes and byte 1 (`approved`) or 2 (`denied`). Tag 102 (`approvalEnded`) carries the request ID and an end byte from 1 to 6. `SessionStateMachine` checks the direction, the negotiation and bit 26. ADR 0020 holds the rules.

> Amended 2026-12-24: `#246` also allocates `ProtocolFeatureSet` bit 27 (`agentCommands`) inside `v1Baseline`. Subject byte 2 of tag 100 is a command of a coding agent. It carries the folder with at most 1024 bytes and the command with at most 16384 bytes and 400 lines. `SessionStateMachine` takes subject byte 2 only with bit 27, and the Host sends it only with bit 27. A test request still needs only bit 26. ADR 0021 holds the rules.

> Amended 2026-12-24: `#245` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 28 (`jobs`) inside `v1Baseline`. `ControlMessage` allocates tags 103 to 105 in `ControlMessage+JobCodec.swift`. Tag 103 (`jobRequest`) carries byte 1 (`follow`), 2 (`stop`), 3 (`press`) or 4 (`open`) and the job ID. A press and an open also carry the question ID and the surface revision, and a press carries the button from 0 to 5. Tag 104 (`jobState`) carries the job ID, the app, the title and one phase. Tag 105 (`jobAnswerResult`) carries the question ID and one typed result. A name has at most 256 bytes, a message 1024 bytes and a question 6 buttons. `SessionStateMachine` checks the direction, the negotiation and bit 28.

> Amended 2026-12-24: `#257` changes when the Host sends tag 51 and not its bytes. The Host looks each half second while a Session is open. An open password field still costs 1 message, and its end costs 1 more.

> Amended 2026-12-25: `B23/S3` (`#266`) stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 29 (`ask`) inside `v1Baseline`. `ControlMessage` allocates tags 106 and 107 in `ControlMessage+AskCodec.swift`. Tag 106 (`askRequest`) carries a task ID and byte 1 (`start`), 2 (`choose`), 3 (`text`), 4 (`alive`) or 5 (`stop`). A request has at most 512 bytes and a text 1024 bytes. Tag 107 (`askState`) carries the task ID and one typed state. A target has a name with at most 256 bytes and a kind. It also has a frame of 4 numbers from 0 to 65535 and a web page flag. Subject byte 3 of tag 100 is one step of Ask, and it needs bits 26 and 29. ADR 0022 holds the rules.

> Amended 2026-12-25: `#200` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 30 (`macPrompts`) inside `v1Baseline`. `ControlMessage` allocates tag 108 (`macPrompt`) with 1 byte. Byte 0 means that no prompt of macOS is open. Bytes 1 to 3 are `password`, `touchID` and `question`, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` checks the direction, the negotiation and bit 30. ADR 0023 holds the rules.

> Amended 2026-12-25: for `#245`, `ControlMessage` allocates tag 109 (`jobSign`) in `ControlMessage+JobCodec.swift` on protocol version 11 under bit 28. It goes from the Host to the Client and carries a question ID and an 8-byte number. Bytes 3 and 4 of tag 103 carry that number after the picture number. No public release has tag 103, so its new length needs no new version.

> Amended 2026-12-26: `#257` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 31 (`leaveField`) inside `v1Baseline`. `ControlMessage` allocates tag 110 (`leaveField`) in `LeaveField.swift`. Kind byte 1 (`leave`) goes from the Client to the Host with a `UInt32` number. Kind byte 2 (`ended`) goes back with the same number and 1 byte: 1 `left`, 2 `stillOpen` or 3 `notAllowedNow`. Any other byte fails with `valueOutOfRange`. `SessionStateMachine` checks the direction, the negotiation and bit 31.

> Amended 2026-12-25: `#164` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 33 (`mouseSideButtons`) inside `v1Baseline`. `MouseButton` adds the raw values 3 (`back`) and 4 (`forward`) on `InputEvent` tag 2. Raw value 5 fails with `valueOutOfRange`. `SessionStateMachine` accepts the two values only on the Host and only with bit 33. The Client sends the three older buttons to a Host without the bit.

> Amended 2026-12-25: `#163` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 34 (`simulatorFingers`) inside `v1Baseline`. `InputEvent` adds tag 21 with one Bool and, when it is true, 4 `Float` values in `0...1` for two fingers. `ControlMessage` adds tag 140 with 1 byte for the state of the Simulator. Byte 0 is `notInFront`, 1 is `ready`, 2 is `needsNewerXcode`, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` checks the direction, the negotiation and bit 34. Tags 21 to 27 of `InputEvent` are in `DeviceInput`, and tags 140 to 159 of `ControlMessage` are in `DeviceMessage`, behind one case each.

> Amended 2026-12-25: `#165` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 35 (`pencil`) inside `v1Baseline`. `InputEvent` adds tag 22 with a phase byte, a count byte and 14 bytes for each sample. A sample has 2 `Float` values in `0...1`, then the pressure, the altitude and the azimuth as `UInt16`. Phases 1 to 6 are `hover`, `down`, `move`, `up`, `cancel` and `leave`. A hover has 1 sample, `cancel` and `leave` have 0, and the others have 1 to 32. Any other count or phase fails with `valueOutOfRange`.

> Amended 2026-12-25: `#247` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 36 (`gamepad`) inside `v1Baseline`. `InputEvent` adds tag 23 for the mouse of a game. Its kind byte is 1 for a turn with 2 `Int16` deltas, or 2 for a mouse button with a button byte and a `Bool`. Tag 24 has the full state of a gamepad in 12 bytes. First come 4 `Int16` axes in `-32767...32767`, and up is positive. Then come 2 trigger bytes and a `UInt16` with 14 button bits. Any other kind, button or value fails with `valueOutOfRange`. No Client sends tag 24 yet, because it waits for the probe of `#106`.

> Amended 2026-12-25: `#248` stays on protocol version 11 and allocates `ProtocolFeatureSet` bit 37 (`microphone`) outside `v1Baseline`. A side offers it only with a real device or capture, and no product has one yet (ADR 0029). `ControlMessage` adds tag 141 from the Host with a `UInt32` number, a `Bool` that ends the consent and a count byte of 0 to 8. Then comes a `UInt32` id and a name of 0 to 96 bytes for each app. Tag 142 from the Client has a `Bool` and the `UInt32` number that it answers. With the bit, the Host takes an `AudioFramePacket` from the Client in the audio lane.

> Amended 2026-12-25: `#247` adds `ControlMessage` tag 143 (`holding`) from the Client with one `Bool`, on protocol version 11 and with bit 36 (`gamepad`). The Client sends `true` before the first held input and `false` after the last lift. Between them, it sends a `ping` each 0.5 seconds. After 2 seconds with no message in that time, the Host lifts all held inputs and keeps the Session. It then sends tag 144 (`letGo`) with no value, and the Client ends its own hold. After 4 pings with no `pong`, the Client ends its hold without tag 144. The two messages have no own bit, because bit 36 and they ship in the same version.

> Amended 2026-12-27: Development builds keep version 11. Bit 39 (`companion`) permits a request from the Client on tag 145 and the result from the Host on tag 146. The request has an ID, a surface revision and one command. The command opens the signed app, sends a shortcut or appends one line to a field with a matching number.

> Amended 2026-12-27: Bit 40 (`windowIcons`) permits two more kinds on tag 63. Kind 5 asks for icons of up to 24 windows with one list revision and different owners. Kind 6 returns one PNG of 96 by 96 pixels with at most 32 KiB. Each answer carries the request ID and the window identity. The first four kinds still need bit 17.

> Amended 2026-12-28: Version 11 reserves bit 43 (`directGamepad`) outside `v1Baseline`. Both peers must offer bits 36 and 43 for input tag 24, including the neutral state. A signed Host offers bit 43 only with its virtual HID port. The Client sends tag 24 only for a game where the owner chose the virtual gamepad. The wire layout stays the same. Mouse turns, mouse buttons and hold messages still need only bit 36.

> Amended 2026-12-29: Version 11 allocates `ProtocolFeatureSet` bit 44 (`permissionPrompts`) inside `v1Baseline`. On tag 108 (`macPrompt`), byte 4 means `permission`, and byte 5 fails with `valueOutOfRange`. The Host sends byte 4 only when both peers agreed on bits 30 and 44, and sends byte 3 (`question`) to an older peer. `SessionStateMachine` checks direction, negotiation and bits 30 and 44 on byte 4.

> Amended 2026-12-30: Version 11 allocates `ProtocolFeatureSet` bits 45 (`passwordPromptFill`), 46 (`passwordTextFocus`), and 47 (`macPromptApprovals`) inside `v1Baseline`. Tag 111 (`passwordFill`) in `PasswordFill.swift` holds kinds 1 to 5 (`state`, `requestChallenge`, `challenge`, `submitApproval`, `result`) with 0 password bytes. Target byte 1 is `systemPrompt` and byte 2 is `secureField`. Tag 112 (`passwordTextFocus`) carries password `TextFocus` values with bits 15 and 46, keeping tag 56 unchanged for older peers. Tag 100 (`approvalRequest`) allocates subject byte 4 (`macPrompt`) with bits 26, 30, and 47. `MacPromptApproval` accepts `permission` or `question` with a title up to 240 UTF-8 bytes and a message up to 1024 UTF-8 bytes. Its allow and deny labels hold 1 to 80 UTF-8 bytes each. `SessionStateMachine` checks direction, negotiation, and feature bits on all three additions.

> Amended 2026-12-31: Version 11 allocates `ProtocolFeatureSet` bit 48 (`biometricReconfirm`) inside `v1Baseline`. Tag 113 (`biometricReconfirm`) in `BiometricReconfirm.swift` holds kinds 1 to 3 (`request`, `cancel`, `result`) with a 16-byte `requestID` and 0 password bytes. Result status bytes 1 to 7 are `approved`, `denied`, `expired`, `refusedScreenLocked`, `refusedRateLimited`, `refusedNotPaired`, and `refusedPending`, and any other byte fails with `valueOutOfRange`. `SessionStateMachine` checks direction, post-negotiation state, and bit 48 on all three kinds. ADR 0017 records the re-confirmation rules.

> Amended 2026-12-31: Version 11 allocates `ProtocolFeatureSet` bit 49 (`askReadiness`) inside `v1Baseline`. Tag 114 (`askReadiness`) holds 1 `Bool`: the Host tells the Client if Ask is on. The Host sends it after `welcome` and after each change. An older Host sends nothing, and the Client then offers Ask as before. The Client cannot turn Ask on. `SessionStateMachine` checks the direction, the negotiation, and bits 29 and 49.

> Amended 2027-01-01: Version 11 allocates `ProtocolFeatureSet` bit 50 (`keyLabels`) inside `v1Baseline`. `InputEvent` adds tag 9 for a key that the phone draws. Its body is the body of tag 4: a `UInt16` key position, a `Bool` and a modifier byte. On tag 9, the position names the sign that the US layout has there. The Host finds that sign on the layout of the Mac and presses its key. The codec refuses a position with no US sign and a modifier bit above 4 with `valueOutOfRange`. Tag 4 keeps the position for hardware keys and the gamepad. `SessionStateMachine` accepts tag 9 only on the Host and only with bit 50. The Client sends tag 4 to a Host without the bit. The modifier byte of tag 4 has 3 free bits. They do not carry the mark, because an older Host keeps each bit as a held modifier.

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
