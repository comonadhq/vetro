# B13/S2 Pairing, Relay, Video, and Host Cleanup Contract

This document gives the facts of the B13/S2 code, each with its file.
It maps the criteria of B13/S2 to automated controls.
The plan in `docs/plans/vetro-v1/B13.md` records the decisions of this change.

## Pairing ready-ack rollback test

- `HostSessionArbiter` holds an internal `pairingRollbackObserver` (`Sources/NetworkAdapters/HostSessionArbiter.swift`).
- `rollbackPeerSave` calls `notifyPairingRollbackCompleted(for:)` after each rollback finishes (`Sources/NetworkAdapters/HostSessionArbiter+Handshake.swift`, `Sources/NetworkAdapters/HostSessionArbiter+PairingSaves.swift`).
- `GatedPeerStore.waitUntilGateEntered` waits on a checked continuation with cancellation support and zero sleeps (`Tests/NetworkAdaptersTests/GatedPeerStore.swift`).
- `earlierSuspendedPairingFailureDoesNotDeleteSecondSuccessfulPairing` forces the first ready ack to fail and waits for the rollback observer (`Tests/NetworkAdaptersTests/QuicLifecycleConcurrencyTests.swift`).
- The test has zero sleeps and zero fixed wall-clock waits. A run where the first ready ack passes fails the test.

## Client keyframe request while awaiting keyframe

- `HardwareVideoRenderer.decodeFrame` calls `requestKeyframeIfNeeded()` when it drops a delta frame while `recoveryState != .streaming` (`apps/ClientApple/Video/HardwareVideoRenderer.swift`).
- `shouldDropForSurfaceRevision` exits before `requestKeyframeIfNeeded()` when the surface is unavailable, so unavailable surfaces send zero requests.
- `keyframeRequestInFlight` keeps the count at one request until `enqueueDecodedSample` enqueues a keyframe or the app becomes active again.
- `HardwareVideoRendererKeyframeTests` tests initial delta drops, surface revision change drops, unavailable surface drops, and reset after a keyframe (`apps/ClientAppleTests/HardwareVideoRendererKeyframeTests.swift`).

## Host relay global flow limit

- `Relay.flowFor` checks the per-node cap (`MaxFlowsPerNode`) first and evicts the least recently used flow of that node (`Packages/VetroTailnet/go/relay/relay.go`).
- When a node is below `MaxFlowsPerNode` and the table hits `MaxFlows`, `evictionCandidateLocked` selects the least recently used flow of a node holding the most flows.
- Each node keeps at most `MaxFlowsPerNode` flows across IPv4 and IPv6 addresses.
- `Packages/VetroTailnet/VetroTailnetGo.xcframework.sha256` records the reproducible SHA-256 checksum of the rebuilt xcframework.

## Durable revoke marks and pairing save wait

- `RevokeMarkStore` defines `loadMarks`, `saveMark(for:)`, and `clearMark(for:)` (`Sources/NetworkAdapters/RevokeMarks.swift`).
- `FileRevokeMarkStore` stores sorted public-key hex strings atomically on disk. `HostRevokeMarks` stores them in the macOS Keychain (`apps/HostMac/Security/HostRevokeMarks.swift`).
- `persistAndInstallPairedPeer` brackets each pairing save and rollback with `beginInFlightPairingSave` and `endInFlightPairingSave` (`Sources/NetworkAdapters/HostSessionArbiter+Handshake.swift`).
- `HostSessionArbiter.revokePeer` removes Session access and cancels pending handshakes before the first wait. The Host closes both lanes without a wait for a write or media setup.
- `HostSessionController.revokePeer` ends the Session of the removed Client before its first wait. So no key, click or answer of that Client counts while a log, the Keychain or the server still works. This rule holds for each removal.
- The erase of the unlock password and the removal of the Pairing run side by side. A slow log does not hold back the removal.
- The Host saves the mark before it waits for Pairing saves and rollbacks. It deletes the peer before it clears the mark.
- A failed delete leaves the mark in place. Pairing, reconnects and probes reject a marked key. On restart, the Host applies all saved marks before it accepts connections.
- If the mark write fails, the arbiter blocks the key in memory. Repeat the revocation before the Host stops.
- `HostQuicServer.listen` and `HostDualWebSocketServer.listen` call `applyPendingRevokeMarks()` before binding listeners (`Sources/NetworkAdapters/HostQuicServer.swift`, `Sources/NetworkAdapters/HostDualWebSocketServer.swift`).
- `HostSessionController` passes `HostRevokeMarks` for Keychain-backed Hosts and applies pending marks on `startHosting` (`apps/HostMac/State/HostSessionController.swift`, `apps/HostMac/VetroHostApp.swift`).

## Client walk trace and Diagnostics export

- `WalkTraceRecorder` records monotonic nanosecond frame present times and input-to-next-frame times when `isEnabled` is true (`apps/ClientApple/Diagnostics/WalkTrace.swift`).
- `WalkTraceRecorder` is off by default and records zero timestamps while off.
- `DisplayPresentationObserver` reads `AVVideoPerformanceMetrics` on `CADisplayLink` ticks while tracing is on and passes refresh timestamps (`apps/ClientApple/Video/DisplayPresentationObserver.swift`).
- `DisplayPresentationObserver` routes delayed polls, skipped refreshes, and multi-frame batches to `recordUnmeasuredPresentationBatch`, so duplicate timestamps never enter `p95FrameIntervalMs` or `inputToNextFrameTimesNs`.
- `HardwareVideoRenderer` records a present time only on `.presented` events, so delayed or dropped frames add zero false times (`apps/ClientApple/Video/HardwareVideoRenderer.swift`).
- `WalkTraceExport` labels its latency scope as vsync-sampled input-to-next-frame and relies on the 240 fps camera spot check for end-to-end latency in `#10`.
- `WorkspaceStore` calls `videoRenderer.walkTrace.recordInputSent()` in both ordinary and release input dispatch paths (`apps/ClientApple/State/WorkspaceStore+Policy.swift`, `apps/ClientApple/State/WorkspaceStore+Session.swift`).
- `DiagnosticsSettingsView` shows a Walk Trace toggle, live counts, p95 figures, a `ShareLink` JSON export, and a Reset Trace action (`apps/ClientApple/UI/Settings/DiagnosticsSettingsView.swift`).

## Host test defaults cleanup

- `HostTailnetSettings.inMemory()` holds isolated settings in memory without writing a plist file (`apps/HostMac/State/HostTailnetSettings.swift`).
- `HostAppBootstrap.makeInitialController` under tests, `makePrivateHostTailnetSettings`, `makeIsolatedHostTailnetSettings`, and `RemoteAccessFixture.makeHost` use `HostTailnetSettings.inMemory()` (`apps/HostMac/VetroHostApp.swift`, `apps/HostMacTests/HostTailnetTestDoubles.swift`, `apps/HostMacTests/ScreenFixtures/RemoteAccess.swift`).
- `withPrivateTestDefaults` removes the persistent domain, synchronizes `CFPreferences`, and unlinks `~/Library/Preferences/<suite>.plist` on teardown (`apps/HostMacTests/HostTailnetTestDoubles.swift`).
- `HostDefaultsCleanupTests` verifies zero leaked Vetro test plist files, isolated settings instances, and zero references to standard defaults in `apps/HostMacTests` (`apps/HostMacTests/HostDefaultsCleanupTests.swift`).

## Acceptance criteria

- An earlier Pairing whose ready ack fails keeps the second committed Pairing record after rollback. The test has zero sleeps [criterion:READY-ACK-1].
- Delta frames dropped while the renderer waits for a keyframe send one keyframe request. Unavailable surfaces send zero, and a keyframe enqueue clears the flag [criterion:KEYFRAME-1].
- At 64 flows across 16 nodes of 4 flows, a new allowed node gets a flow from a 4-flow node. Each node keeps 4 flows or fewer across IPv4 and IPv6 [criterion:RELAY-CAP-1].
- A revoke saves a durable mark and waits for in-flight pairing saves and rollbacks of that Client. After return, zero writes occur, and a Host restart after any stop loads zero records [criterion:REVOKE-1].
- With a test clock, 300 presented frames and 20 inputs export exact fixture p95 figures. Off mode records zero entries, and display-dropped frames add zero entries [criterion:WALK-TRACE-1].
- A full VetroHost test run leaves zero new Vetro plist files in `~/Library/Preferences`. Each suite stays isolated, and zero tests use standard defaults [criterion:HOST-PLIST-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| READY-ACK-1 | `ready-ack-keeps-second-pairing` | `Tests/NetworkAdaptersTests/QuicLifecycleConcurrencyTests.swift` | "Earlier suspended pairing failing ready ack keeps second pairing" |
| KEYFRAME-1 | `renderer-requests-one-keyframe` | `apps/ClientAppleTests/HardwareVideoRendererKeyframeTests.swift` | "Delta frames while awaiting keyframe send one request and clear on keyframe" |
| RELAY-CAP-1 | `relay-global-limit-evicts-heaviest-node` | `Packages/VetroTailnet/go/relay/relay_test.go` | `TestSixteenFourFlowNodesYieldLeastRecentlyUsedFlowToANewNode` |
| REVOKE-1 | `revoke-waits-for-pairing-save` | `Tests/NetworkAdaptersTests/PairingRevokeRaceTests.swift` | "Revoke waits for a held pairing save and its rollback before returning" |
| WALK-TRACE-1 | `walk-trace-records-present-and-input` | `apps/ClientAppleTests/WalkTraceTests.swift` | "300 frames and 20 inputs match fixture p95s and export JSON" |
| HOST-PLIST-1 | `host-tests-leave-zero-plists` | `apps/HostMacTests/HostDefaultsCleanupTests.swift` | "Host test defaults helpers leave zero plist files in Preferences" |

These tests also guard the criteria, with no marker:

- RELAY-CAP-1: `TestFlowCapReplacesHeaviestNodeFlowForANewPeer` and `TestGlobalLimitEvictsHeaviestNodeAndKeepsSingleFlowNode` in `Packages/VetroTailnet/go/relay/relay_test.go`.
- REVOKE-1: "A Host restart after a stop at each revoke or save write leaves zero records of the revoked Client" in `Tests/NetworkAdaptersTests/PairingRevokeRaceTests.swift` and "HostSessionController default revoke store reuses KeychainPeerStore backend when revokeMarkStore is nil" in `apps/HostMacTests/KeychainPeerStoreTests.swift`.
- WALK-TRACE-1: "With the walk trace off, the renderer records zero present times and zero inputs", "A ready sink that delays or drops frames records only actual presentation times", and "DisplayPresentationObserver uses refresh timestamps and quarantines delayed batched metrics" in `apps/ClientAppleTests/WalkTraceTests.swift`.
- HOST-PLIST-1: "Two private Host tailnet settings instances never share values" and "Zero HostMacTests source files touch the standard defaults suite" in `apps/HostMacTests/HostDefaultsCleanupTests.swift`.

## Formal model

- `B06 D9` changes `B13 D12` for revocation. `formal/HostSession.tla` still models a successful Pairing as one action.
- `ActivePeerIsAuthorized` and `PendingPeersAreAuthorized` require paired peers without revocation marks for active Sessions and pending reconnects.
- `SingleUsePairingTicket` prevents a second Pairing with the same ticket.
- `RevokePeer` blocks the key and removes its pending reconnects. If the Client has an active Session, the Host ends it and releases the Session Hold.
- `DeletePeer` removes the stored peer. Only then can `ClearMark` remove the block.
- `PeerRevocationTests.swift` covers blocked writes, media setup and store failures. `PairingRevokeRaceTests.swift` and `QuicLifecycleConcurrencyTests.swift` cover concurrent saves, rollback and restart.
