# B13/S1 Timing Tests and Host Name Dial Contract

This document gives the facts of the B13/S1 code, each with its file.
It maps the criteria of B13/S1 to automated controls.
The plan in `docs/plans/vetro-v1/B13.md` records the decisions of this change.

## QUIC dial by host name

- `makeClientQuicParameters` gives each Client QUIC dial a required local endpoint (`Sources/NetworkAdapters/QuicFraming.swift`).
- `freshEphemeralLocalEndpoint` gives `0.0.0.0:0` for an IPv4 literal. It gives `[::]:0` for an IPv6 literal and for a host name.
- Port 0 makes Network.framework pick a fresh local port. So a dial cannot take the port of an earlier flow with the swapped port pair.
- An endpoint that is not a host and port gets no required local endpoint.
- The dial path does not redial after error 48.
- Route dials resolve a host name to IP literals first (`TailscaleAddressClassifier.resolveDialTarget`). So they take the IP literal cases.
- In the tests, a host name that is an IP literal takes the port of an earlier flow when it gets no required local endpoint. Then the second dial fails with error 48.
- This IP literal name case, `127.0.0.1` or `::1` as a `.name` host, is the error 48 case of QUIC-NAME-1.
- A dial by `localhost` connects with `[::]:0` to a Host that listens on only `127.0.0.1` or on only `::1`. In the tests it got a fresh local port also with no required local endpoint.
- The macOS hosts file maps `localhost` to `127.0.0.1` and `::1`. So these tests need no mDNSResponder record.
- `makeHostNWListener` listens on one local host when its caller gives one (`Sources/NetworkAdapters/QuicFraming.swift`).
- For the tailnet relay, the ingress gives `127.0.0.1`. The `.network` ingress gives no local host in production, so its listener takes all addresses (`Sources/NetworkAdapters/HostTailnet.swift`).

## Dual-WSS probe bind clock

- `HostDualWebSocketServer` takes a `probeBindClock`. The default is the continuous clock (`Sources/NetworkAdapters/HostDualWebSocketServer.swift`).
- The Host keeps a probe bind TTL of 10 s on that clock.
- `ProbeBindDeadline` holds one deadline on the probe bind clock (`Sources/NetworkAdapters/HostDualWebSocketServer+Probe.swift`).
- That deadline drives the cleanup task, the bind check and the prune check in `pruneExpiredBinds` (`HostDualWebSocketServer+Media.swift`).
- `ManualTestClock` lets a test move the probe bind clock, and gives its count of pending sleeps (`Tests/NetworkAdaptersTests/ManualTestClock.swift`).
- The ordered probe test waits until the manual clock holds a pending cleanup sleep. Only then does it move the clock.

## Test waits

- `HostDualWebSocketServer` calls the stream tracked hook that a test sets, each time it starts to track a stream (`setStreamTrackedHook`).
- The 2 shutdown tests of the Dual-WSS server subscribe to these events before the sockets connect, and wait for 2 events (`Tests/NetworkAdaptersTests/StalledHostSockets.swift`).
- Both tests require a successful media upgrade. Then they wait on each close event.
- The deadline test sets the media bind timer to 120 s, past the suite limit. So only the 0.2 s handshake deadline can close the stalled media socket.
- The pure heartbeat tests check the pong, the local ping and the expiry at exact `Duration` values.
- A peer ping with the tag of the outstanding local ping gets a pong, and it clears no local ping.
- The heartbeat teardown test waits on the Client close and the Host disconnect event. It has no 2.85 s or 3 s check.
- `waitUntilFailoverCondition` has no deadline of its own (`apps/ClientAppleTests/ClientFailoverTestDoubles.swift`).
- That helper returns when its condition holds. It records an issue when the suite time limit cancels the test.
- The changed failover tests wait on the store state. They hold no fixed sleep.
- The LAN failover test awaits `handleNetworkPathChange` for one Wi-Fi update. After that, the store must hold no failover task and the same tailnet Session.
- Each changed timing test suite has a time limit of 1 min. A wait with no deadline ends at that limit.
- Step 7 changed only how each Host test makes its settings. Those Host suites have no suite time limit.

## Product timeouts that tests set

- Some changed tests set a product timeout of the code under test. These timeouts are product parameters, not test waits.
- A test that sets one of these timeouts can fail when the Mac stalls for longer than that timeout.
- `probeWinner` gives each QUIC and Dual-WSS probe a timeout of 1 s (`TransportIntegrationFailoverTests.swift`). A probe to a stopped route ends at that timeout.
- `probeWinner` also gives `perRouteTimeout` 1 s, and `OrderedRouteProbe` does not read that value.
- The deadline test of DWSS-STOP-1 sets a handshake deadline of 0.2 s. The media upgrade must finish inside that deadline.
- The suffix fallback test sets connect and Welcome timeouts of 80 ms (`ClientFailoverTests.swift`).

## Relay latency budget

- `go test` with the build tags runs a functional relay check over a test tailnet, and no p50 or loss budget (`TestClientPacketPathCarriesDatagramsThroughTheHostRelay` in `Packages/VetroTailnet/go/node/live_test.go`).
- The budget test runs only with the `relayperf` build tag (`Packages/VetroTailnet/go/relay/measure_perf_test.go`).
- `.github/workflows/relay-perf.yml` runs the budget test each night on `main`, and by hand.
- It also runs the budget test on each PR that changes `Packages/VetroTailnet/go/relay/`, `go.mod`, `go.sum` or `build-tags` in `Packages/VetroTailnet/go/`.
- With `VETRO_RELAY_PERF_DELAY=5ms`, the relay sleeps 5 ms for each datagram, and the budget test fails.
- The relay perf job also runs `go vet` with the `relayperf` tag.
- The functional relay test accepts a DERP path. Only the budget test waits for a direct path.

## Host test settings

- `HostTailnetSettings.init` and `HostSessionController.init` have no default settings (`apps/HostMac/State/`).
- `makeInitialController` accepts live defaults and `@autoclosure` Keychain stores from its caller (`apps/HostMac/VetroHostApp.swift`). Those five stores are `identityStore`, `tailnetStateKeyStore`, `peerStore`, `revokeMarkStore`, and `cloudflareConfigStore`.
- The live Host passes `UserDefaults.standard` and the default Keychain stores. The test path of `makeInitialController` makes a private suite and evaluates 0 Keychain autoclosures.
- The smoke test passes a private suite and stub Keychain backends to both paths and counts autoclosure evaluations. The test path evaluates 0 store closures and reads no stored sign-in or Cloudflare draft. The live path evaluates each of the five store closures once and touches 0 `login.keychain-db` items.
- Each Host test passes a private suite from `makeIsolatedHostTailnetSettings` (`apps/HostMacTests/HostTailnetTestDoubles.swift`).
- Regular `apps/HostMacTests/` runs never read or write the system Keychain. Every `SecItem` and `SecKeychain` call stays inside `SystemKeychainRecordBackend`, which blocks calls under tests unless `VETRO_RUN_SYSTEM_KEYCHAIN_TESTS=1`.
- When `revokeMarkStore` is `nil`, `HostSessionController` reuses the backend of an injected `KeychainPeerStore` instead of opening the system Keychain.

## Acceptance criteria

- A Host listens on a former Client port. 2 QUIC dials by an IP literal host name both connect. With no required local endpoint for a name, the second dial fails with error 48. Dials by `localhost` to a Host on only `127.0.0.1`, or on only `::1`, connect too. IP literal dials keep their fresh local port [criterion:QUIC-NAME-1].
- `stop()` and the handshake deadline each close a stalled raw socket and an upgraded, stalled media socket. The 2 tests wait on events, with 0 sleeps and 0 test timeouts [criterion:DWSS-STOP-1].
- `waitUntilFailoverCondition` ends only when its condition holds or the suite time limit cancels the test [criterion:FAILOVER-WAIT-1].
- The ordered probe test waits for a pending cleanup sleep on a manual clock, and moves that clock by the probe bind TTL. Then the cleanup task drops the bind, and the bind count falls to 0. A cleanup on another clock fails it [criterion:PROBE-TTL-1].
- A peer ping 1 ms before the interval, and a peer ping with the outstanding tag, each get a pong. The local ping and the expiry keep their exact times [criterion:HEARTBEAT-1].
- `go test` with the build tags asserts no p50 or loss budget. The relay perf job asserts them [criterion:RELAY-PERF-1].
- With a stored sign-in in live defaults, the test path of `makeInitialController` reads no stored sign-in and evaluates 0 Keychain autoclosures. Each VetroHost test passes [criterion:HOST-DEFAULTS-1].
- Regular `apps/HostMacTests/` runs make 0 system Keychain calls. Every `SecItem` and `SecKeychain` call stays in `SystemKeychainRecordBackend`, and test runs require `VETRO_RUN_SYSTEM_KEYCHAIN_TESTS=1` [criterion:HOST-KEYCHAIN-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| QUIC-NAME-1 | `quic-host-name-dial` | `Tests/NetworkAdaptersTests/QuicHostNameDialTests.swift` | "Two QUIC dials by an IP literal host name connect on a former Client port" |
| DWSS-STOP-1 | `dwss-stop` | `Tests/NetworkAdaptersTests/DualWebSocketHardeningTests.swift` | "Tunnel shutdown closes stalled pre-upgrade TCP and stalled /v1/ws/media sockets" |
| FAILOVER-WAIT-1 | `fo-client-lan-failover` | `apps/ClientAppleTests/ClientFailoverTests.swift` | "Wi-Fi drop fails over LAN to Tailscale and survives Wi-Fi return" |
| FAILOVER-WAIT-1 | `fo-suffix-and-exhaustion` | `apps/ClientAppleTests/ClientFailoverTests.swift` | "Post-probe failures try suffix routes and exhaustion waits for path" |
| FAILOVER-WAIT-1 | `fo-invalidation-and-precedence` | `apps/ClientAppleTests/ClientFailoverInvalidationTests.swift` | "Invalidation closes stale candidates without installing backend" |
| PROBE-TTL-1 | `fo-ordered-probe` | `Tests/NetworkAdaptersTests/TransportIntegrationFailoverTests.swift` | "Ordered probe selects LAN over Tailscale and Cloudflare and cancels losers" |
| HEARTBEAT-1 | `heartbeat-times` | `Tests/NetworkAdaptersTests/DualWebSocketTeardownAndHeartbeatTests.swift` | "Peer pings before the interval or with the outstanding tag move no ping or expiry" |
| RELAY-PERF-1 | `relay-perf-budget` | `.github/workflows/relay-perf.yml` | "Run the relay p50 and loss budget test" |
| HOST-DEFAULTS-1 | `host-test-defaults` | `apps/HostMacTests/VetroHostSmokeTests.swift` | "Test-host bootstrap uses no Keychain, no Tailnet Node and no stored sign-in" |
| HOST-KEYCHAIN-1 | `host-tests-no-system-keychain` | `apps/HostMacTests/HostKeychainUnderTestsTests.swift` | "No store of the Host reaches the system Keychain under tests" |
| HOST-KEYCHAIN-1 | `host-keychain-adapter` | `apps/HostMacTests/HostKeychainUnderTestsTests.swift` | "Only the guarded adapter calls the Keychain of macOS, one time for each call" |

The FAILOVER-WAIT-1 controls run the wait helper in the failover flows. No control fails when the helper gets a fixed deadline back, because such a control must wait past that deadline.

These tests also guard the criteria, with no marker:

- QUIC-NAME-1: "Two QUIC dials by localhost connect on a former Client port to a Host on one loopback address" in `QuicHostNameDialTests.swift`. Each case fails when a name dial gets a local endpoint of the other family. It passes also with no required local endpoint for a name.
- QUIC-NAME-1: "A probe dials beside an active Session when the Host listens on a port that an earlier Client used" in `QuicTransportTests.swift`.
- DWSS-STOP-1: "Handshake deadline closes stalled pre-upgrade TCP and stalled /v1/ws/media sockets automatically" in `DualWebSocketHardeningTests.swift`.
- FAILOVER-WAIT-1: each test of `ClientFailoverEdgeRegressionTests.swift` that calls `waitUntilFailoverCondition`.
- HEARTBEAT-1: "Heartbeat policy tears down stalled control writes" in `DualWebSocketReliabilityTests.swift`.
- HEARTBEAT-1: "Default heartbeat tick cadence expires within 2.5 seconds even after boundary misses" in `DualWebSocketTeardownAndHeartbeatTests.swift`.
- RELAY-PERF-1: `TestClientPacketPathCarriesDatagramsThroughTheHostRelay` in `Packages/VetroTailnet/go/node/live_test.go`.
- HOST-DEFAULTS-1: "With the window closed, the menu bar says Not signed in until Vetro opens the sign-in page" in `HostRemoteSetupTests.swift`.

## Formal model

- `formal/TransportFailoverSafety.tla` models the ordered probe and the symmetric Dual-WSS teardown.
- `OrderedRoutePriority` holds: a probe winner installs only after each higher-priority eligible route fails, and only once.
- The proof links `InstallWinner` to 2 code steps.
- `OrderedRouteProbe.preferred` selects the probe result of the winner route. This is the priority guard of `InstallWinner` (`Sources/NetworkAdapters/OrderedRouteProbe.swift`).
- `applyInstalledFailoverState` installs the Session of the failover dial. This is the install update of `InstallWinner` (`apps/ClientApple/State/WorkspaceStore+Failover.swift`).
- `dialSuffix` runs between these 2 steps (`apps/ClientApple/State/ClientRouteDialer+FailoverDial.swift`). It dials the winner route first. When a dial fails, it dials the next later route.
- So the Session can install on a later route than the probe winner. The model has no such dial step.
- `SymmetricTeardownAndInputRelease` holds: a drop of one Dual-WSS lane closes both lanes and releases the held input.
- The model has no clocks, ports, heartbeat times or settings. The tests above cover them.
