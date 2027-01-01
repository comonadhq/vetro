# B05/S2 System Audio, File Drop, and Weighted Media Lanes Contract

This document gives the facts of the B05/S2 code, each with its file.
It maps the acceptance criteria of B05/S2 to automated controls and the TLA+ model.
The plan in `docs/plans/vetro-v1/B05.md` records the decisions of this change.

## Protocol v7 and weighted media lanes

- `ControlMessage.currentProtocolVersion` increases from 6 to 7 (`Sources/CoreProtocol/ControlMessage.swift`).
- `ControlMessage` adds tags 18 to 21 for `clientActivity`, `setAudioEnabled`, `audioState`, and `fileTransfer` (`Sources/CoreProtocol/ProductivityControl.swift`).
- `BulkFrame` defines Client-to-Host `offer`, `chunk`, `complete`, and `cancel` frames with 2 GB and 16 KiB bounds (`Sources/CoreProtocol/BulkFrame.swift`). `docs/reference/b22-s1-photos-and-images-contract.md` has the rules for large files.
- `FileReceiveLedger` tracks Session ownership, `128 KiB` credit windows, byte limits, and busy isolation (`Sources/CoreProtocol/FileReceiveLedger.swift`).
- `MediaFrameDecoder` parses `.video`, `.audio`, and `.bulk` payloads and rejects wrong sender roles (`Sources/CoreProtocol/MediaDispatch.swift`).
- `MediaLaneQueues` separates `.video` (1-slot keyframe latch), `.audio` (6-packet, 48 KiB ring), and `.bulk` (8-frame, 128 KiB FIFO) (`Sources/TransportCore/MediaLaneQueues.swift`).
- The single post-dequeue cipher writer serves lanes in `1:2:1` video, audio, and bulk order across QUIC and Dual-WSS (`Sources/NetworkAdapters/DualWebSocketMediaChannel.swift`, `Sources/NetworkAdapters/ClientQuicTransport+MediaLanes.swift`, `Sources/NetworkAdapters/HostSessionArbiter+MediaLanes.swift`).

## Host system audio and file drop

- `AudioToolboxOpusEncoder` encodes 48 kHz stereo 20 ms PCM into Opus packets through `AVAudioConverter` (`Sources/CapturePipeline/AudioToolboxOpusEncoder.swift`).
- `SystemAudioPipeline` fences capture by foreground demand and epoch so stale audio stops immediately (`Sources/CapturePipeline/SystemAudioCapture.swift`).
- `HostSessionController+Audio` stops Host capture when `clientActivity` leaves foreground or when the foreground lease expires (`apps/HostMac/State/HostSessionController+Audio.swift`).
- `LocalDownloadsStaging` creates private `0o700` staging directories and commits files to `~/Downloads` through exclusive `link()` (`apps/HostMac/FileDrop/LocalDownloadsStaging.swift`).
- `HostFileReceiver` checks incremental SHA-256 and exact byte counts before commit and deletes partials on View-Only, cancel, or revocation (`apps/HostMac/FileDrop/HostFileReceiver.swift`).

## Client foreground playback and file drop sender

- `ClientAudioPolicy` allows playback only while requested, on the screen, and unlocked (`apps/ClientApple/Audio/ClientAudioPolicy.swift`).
- An interruption, for example Control Center for the volume, keeps the sound. The Host then still gets the foreground activity and the lease. The Client turns the clipboard of the Mac off for this time, with its own message (`WorkspaceStore.syncAudioLifecycleSynchronously`).
- With no Mac sound, an interruption sends the background activity, as before.
- `ClientAudioPlaybackEngine` decodes Opus packets through `AudioToolboxOpusDecoder` and mutes synchronously on background or Privacy Lock (`apps/ClientApple/Audio/ClientAudioPlaybackEngine.swift`).
- `ClientFileDropSender` streams 16 KiB chunks inside Host credit limits and cancels transfers on credit timeout (`apps/ClientApple/FileDrop/ClientFileDropSender.swift`).
- Each file message names its Mac, with the name that Switch Mac shows (`apps/ClientApple/State/WorkspaceStore+FileDrop.swift`).
- When a Session ends, a file that the phone prepares or sends stops. Its message names the file and the Mac. It stays until Dismiss or the next file, also in a Session with a different Mac. The first screen shows it too.
- The message of a saved file goes away when a Session with a different Mac starts. A reconnection to the same Mac keeps each message.
- A file with no final answer of its Mac can be missing there. Its message stays until Dismiss or the next file, as the message of a stopped file does.
- `apps/ClientApple/Resources/Info.plist` ships zero `UIBackgroundModes: audio` entries.
- `WorkspaceRootView` dismisses the file picker on Privacy Lock, and `MacPanelView` holds the audio and file controls (`apps/ClientApple/UI/WorkspaceRootView+Workspace.swift`, `apps/ClientApple/UI/Deck/MacPanelView.swift`).

## Acceptance criteria

- When audio is on, the Host sends 48 kHz stereo 20 ms Opus over encrypted `.audio` for foreground playback only. An interruption of iOS keeps the sound and stops the clipboard. Background or Privacy Lock mutes output locally, stops Host capture after a bounded lease, and discards queued audio. The Client ships zero `UIBackgroundModes: audio` [criterion:PROD-AUDIO-1].
- For a Client file drop up to 2 GB, the Host binds staging to the active Session and streams credit-gated `.bulk` chunks. Incremental SHA-256 and byte counts gate exclusive `~/Downloads` commit. Revocation or failure halts credit and deletes partials. Each message of the Client names the Mac, and a stopped file keeps its message until Dismiss [criterion:PROD-FILE-1].
- Simultaneous video, audio, and bulk transfer on Dual-WSS and QUIC keep `1:2:1` weighted service and bounded control latency. Keyframes stay intact, credit timeouts abort bulk transfers, and `/v1/ws/control` never stalls [criterion:PROD-BULK-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| PROD-AUDIO-1 | `wire-b05-s2-v7` | `Tests/CoreProtocolTests/ProductivityProtocolTests.swift` | "Protocol v7 round-trips tags 18 to 21" |
| PROD-AUDIO-1 | `host-audio-foreground-lease` | `apps/HostMacTests/HostAudioAndFileDropTests.swift` | "Host streams Opus in foreground and stops on lease expiry" |
| PROD-AUDIO-1 | `client-audio-foreground-only` | `apps/ClientAppleTests/ClientAudioAndFileDropTests.swift` | "Client plays audio only in foreground and mutes on background" |
| PROD-AUDIO-1 | `client-audio-interruption` | `apps/ClientAppleTests/ClientAudioInterruptionTests.swift` | "An inactive moment keeps the sound, and the background mutes it at once" |
| PROD-AUDIO-1 | `client-audio-interruption-lock` | `apps/ClientAppleTests/ClientAudioInterruptionTests.swift` | "A lock mutes the sound until the unlock" |
| PROD-AUDIO-1 | `client-audio-interruption-clipboard` | `apps/ClientAppleTests/ClientAudioInterruptionTests.swift` | "An inactive phone takes no copy of the Mac" |
| PROD-AUDIO-1 | `client-activity-no-audio` | `apps/ClientAppleTests/ClientAudioInterruptionTests.swift` | "With no sound, the Mac still hears that the phone is inactive" |
| PROD-AUDIO-1 | `client-no-background-audio-mode` | `apps/ClientAppleTests/ClientAudioAndFileDropTests.swift` | "Client bundle declares zero UIBackgroundModes audio" |
| PROD-FILE-1 | `wire-b05-s2-v7` | `Tests/CoreProtocolTests/ProductivityProtocolTests.swift` | "Protocol v7 round-trips tags 18 to 21" |
| PROD-FILE-1 | `host-file-drop-verified-commit` | `apps/HostMacTests/HostAudioAndFileDropTests.swift` | "Host verifies SHA-256 and commits exclusively without overwrite" |
| PROD-FILE-1 | `host-file-drop-revocation-cleanup` | `apps/HostMacTests/HostAudioAndFileDropTests.swift` | "Host halts credit and deletes partials on revoke or view-only" |
| PROD-FILE-1 | `client-file-drop-credit-timeout` | `apps/ClientAppleTests/ClientAudioAndFileDropTests.swift` | "Client file drop cancels on credit stall timeout" |
| PROD-FILE-1 | `client-file-drop-viewonly-blocked` | `apps/ClientAppleTests/ClientAudioAndFileDropTests.swift` | "Client file drop blocks with zero bulk frames in View-Only mode" |
| PROD-FILE-1 | `file-message-mac-name` | `apps/ClientAppleTests/MacSwitchTests+Files.swift` | "Each file message names its Mac, also with two Macs of one name" |
| PROD-FILE-1 | `file-stopped-message` | `apps/ClientAppleTests/MacSwitchTests+Files.swift` | "A file that stops keeps its message with its Mac until Dismiss" |
| PROD-FILE-1 | `file-stopped-early` | `apps/ClientAppleTests/MacSwitchTests+Files.swift` | "A file that the phone only prepares also keeps its message" |
| PROD-FILE-1 | `file-sent-message` | `apps/ClientAppleTests/MacSwitchTests+Files.swift` | "A saved file loses its message at a different Mac, an unconfirmed one keeps it" |
| PROD-BULK-1 | `prod-bulk-weighted-lanes` | `Tests/NetworkAdaptersTests/MediaLaneIntegrationTests.swift` | "QUIC applies weighted lanes, control priority, and flushAudio" |
| PROD-BULK-1 | `prod-dualwss-control-no-stall` | `Tests/NetworkAdaptersTests/MediaLaneIntegrationTests.swift` | "Dual-WSS preserves keyframes, 1:2:1 lanes, and control" |

These tests also guard the criteria, with no marker:

- PROD-AUDIO-1: "AudioToolboxOpusEncoder encodes 48 kHz stereo 20 ms PCM to valid Opus decodable by AVAudioConverter" in `Tests/CapturePipelineTests/SystemAudioPipelineTests.swift`.
- PROD-AUDIO-1: "AudioToolboxOpusDecoder decodes real 48 kHz stereo Opus packets on iOS" in `apps/ClientAppleTests/ClientAudioAndFileDropTests.swift`.
- PROD-FILE-1: "Host peer revocation mid-transfer deletes staging partial and writes nothing to Downloads" in `apps/HostMacTests/HostAudioAndFileDropTests.swift`.
- PROD-BULK-1: "Weighted service preserves 1:2:1 video:audio:bulk order without evicting keyframes" in `Tests/TransportCoreTests/MediaLaneQueuesTests.swift`.

## Formal model

- `formal/MediaLaneSafety.tla` and `formal/MediaLaneSafety.cfg` model weighted lanes, single-point encryption nonces, Dual-WSS control separation, and QUIC writer timeouts. They also model Session-bound control failure, destination slot occupancy, Session ownership, and foreground audio.
- Nine domain safety invariants, `TypeOK`, `ControlAvailableDuringBulkStall`, and `QuicBulkStallTimesOut` pass TLC with one worker across 115,200 distinct states.
- Each negative control fails TLC on its target invariant or temporal property:

| Invariant or property | Injected defect | Observed TLC failure |
|---|---|---|
| `MediaNonceMatchesWrites` | Advance `mediaNonce` inside `FlushAudio` without a write | `Invariant MediaNonceMatchesWrites is violated.` |
| `IndependentQueueBounds` | Allow `EnqueueAudio` to exceed `AudioMaxPackets` | `Invariant IndependentQueueBounds is violated.` |
| `KeyframeNotEvictedByOtherLanes` | Clear `videoSlot` inside `EnqueueAudio` | `Invariant KeyframeNotEvictedByOtherLanes is violated.` |
| `BulkPrefixDelivery` | Append `FileTotalChunks` instead of `sentChunks + 1` in `EnqueueBulkChunk` | `Invariant BulkPrefixDelivery is violated.` |
| `CreditBound` | Remove `sentChunks < creditLimit` from `EnqueueBulkChunk` | `Invariant CreditBound is violated.` |
| `NoForbiddenWrite` | Remove `~viewOnly` from `StartFileOffer` | `Invariant NoForbiddenWrite is violated.` |
| `VerifiedExclusiveCommit` | Commit in `CompleteAndCommitFile` when `digestValid` is false, or write `targetSlot = 1` when slot 1 is occupied | `Invariant VerifiedExclusiveCommit is violated.` |
| `AudioSilentWhenBlocked` | Keep `hostAudioActive` unchanged in `ExpireForegroundLease` | `Invariant AudioSilentWhenBlocked is violated.` |
| `NoCrossSessionControlDelivery` | Keep `controlOwnerSession` set in `TimeoutStalledQuicWriter` | `Invariant NoCrossSessionControlDelivery is violated.` |
| `ControlAvailableDuringBulkStall` | Guard Dual-WSS `DeliverControlFrame` on `mediaWriter = "idle"` | `Error: Temporal properties were violated.` |
| `QuicBulkStallTimesOut` | Remove `WF_vars(TimeoutStalledQuicWriter)` from `Spec` | `Error: Temporal properties were violated.` |
