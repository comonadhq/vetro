# Remote Sign-In Sketch Rationale

This page records the Phase A and Phase B result of the architect workflow for remote sign-in.
The sketch is on branch `sketch/remote-sign-in`. It has types, signatures and `not implemented` bodies only.
Facts F1 to F11 refer to the S1 facts brief and to `docs/research/remote-sign-in-embedded-tailnet.md` on branch `research/remote-sign-in-embedded-tailnet`.

## Problem

The Host must sign in to Tailscale as its own embedded node `<hostname>-vetro` and show one pairing QR.
The Client scans the QR, joins as `<device>-vetro`, pins the Host Noise key, and connects over the tailnet.
Neither side needs the Tailscale app. Later, the same "sign in, then scan" flow must cover Cloudflare Tunnel.

These constraints make the shape unclear:

- Direct QUIC uses Network.framework (`Sources/NetworkAdapters/QuicFraming.swift`). Network.framework cannot reach a userspace tailnet address (F7).
- The libtailscale C API has no packet API. Its stream socketpair loses datagram boundaries (F7).
- The `/whois` gate runs before Noise for each source in `100.64.0.0/10` or `fd7a:115c:a1e0::/48` (`HostSessionArbiter+Tailscale.swift:34-81`). `formal/TailscaleTransportSafety.tla` proves `TailscalePeerAuthorizedBeforeNoise`.
- A swap of the LocalAPI client evicts each Tailscale session (`HostSessionArbiter+Tailscale.swift:7-24`). No app code calls the swap today.
- The Client tier gate runs before each socket (`FreeTierNeverDialsOrHoldsTailscale`). The Host has no tier gate (ADR 0004 D1).
- The pairing ticket is single use and lives 120 s (`PairingRegistry.swift:21`). A phone sign-in can take longer than 120 s.
- `TransportProfile.tailscaleDirect` caps video at 12 Mbps and 60 fps (`Sources/RateControl/AdaptiveRateController.swift:30-46`).
- ADR 0004 promises zero telemetry. tsnet uploads logs to `log.tailscale.com` by default (F8).
- Package.swift has no external dependency (F6). CI runs `swift build` and `swift test` with no Go step.

### Phase A record (how and why)

- How. QUIC carries `lan://` and `ts://`. Dual-WSS through `cloudflared` carries `cf://` and `cfq://`. Both listeners share one `HostSessionArbiter`.
- How. `HostQuicServer.authenticatePeer` reads the raw handshake, calls `authorizeTailscalePeer`, and only then consumes the ticket and runs Noise.
- How. `HostSessionController` holds the LocalAPI client as a `let`. Only `HostTailscalePolicyRollbackTests` calls `setTailscaleLocalAPIClient`.
- How. A tailnet peer that dials the LAN address of the Host skips `/whois` and runs as `.localNetwork`.
- Why. ADR 0002 D1 and plan D3 chose Direct QUIC for Tailscale (user decision R1). Plan premise P1 depends on QUIC over Tailscale.
- Why. PR #23 added the `/whois` gate, the generation counters and the TLA+ model. Its review fixed several ordering defects. This record is a reason to keep the gate code as it is.
- Why. ADR 0005 D1 requires $0 Comonad infrastructure for Personal. A user-owned tailnet meets that rule.

## Usage (caller's view)

Host bootstrap in `apps/HostMac/VetroHostApp.swift`:

```swift
let tailnet = HostTailnet(
    driver: GoTailnetNodeDriver(),
    configuration: TailnetNodeConfiguration(
        nodeName: .vetroNode(deviceName: Host.current().localizedName ?? "mac"),
        stateDirectory: applicationSupport.appending(path: "tailnet"),
        stateKey: try keychain.tailnetStateKey()
    )
)
let controller = HostSessionController(arbiterFactory: ..., tailnet: tailnet)
```

Host hosting start and pairing routes:

```swift
server = HostQuicServer(
    arbiter: arbiter,
    configuration: config,
    remoteAddressExtractor: tailnet.remoteAddressExtractor
)
await tailnet.serve(quicLoopbackPort: boundPort, arbiter: arbiter)

for await state in await tailnet.stateUpdates() {
    tailnetState = state
}

if let route = tailnetState.pairingRoute {
    endpoints.append(route.canonicalString)
}
```

Host menu bar card. Each state has one action:

```swift
switch controller.tailnetState {
case .stopped, .signedOut:
    Button("Sign in") { Task { await tailnet.signIn() } }
case let .awaitingLogin(login):
    Link("Open the sign-in page", destination: login.url)
case .awaitingApproval:
    Text("Approve this Mac in the admin console")
case .starting:
    ProgressView()
case let .running(node):
    Text(node.route.magicDNSName)
case let .failed(failure):
    FailureRow(failure)
}
```

Client dial in `ClientRouteDialer` and lapse in `WorkspaceStore`:

```swift
let tailnet = ClientTailnet(
    driver: GoTailnetNodeDriver(),
    configuration: configuration,
    isRemoteRouteAllowed: { await entitlements.current().canUseBYORemote }
)

case let .tailnet(route):
    let target = try await tailnet.dialTarget(for: route, timeout: .seconds(3))
    return ResolvedDialTarget(
        effectiveRoute: .tailnet(route),
        dialHosts: [TailnetDialTarget.loopbackHost],
        port: target.loopbackPort
    )

await tailnet.revoke()
```

Client pairing flow:

1. The Client scans the v2 QR. A Free Client drops the `ts://` route, as today.
2. The Client pairs on the first route that it can reach now, normally `lan://`. The ticket is then used.
3. A Personal Client with a `ts://` route offers "Set up remote access". `signIn()` publishes `awaitingLogin(url)`.
4. The user signs in on the phone, or opens the URL on the Mac (F8). The node goes to `running`.
5. Later reconnects use `dialTarget(for:timeout:)` with `Noise_IK` and no ticket.
6. If no route works before the ticket expires, the Client asks the user to sign in and scan a new QR.

## Shape

### Module map

| File | Module | Role |
|---|---|---|
| `Sources/TransportCore/TailnetRoute.swift` | TransportCore (pure) | `TailnetNodeName`, `TailnetDomain`, `TailnetRoute`, `TailnetParseError` |
| `Sources/TransportCore/TailnetNodeState.swift` | TransportCore (pure) | `TailnetNodeState`, the pure `project(_:)`, `TailnetBackendSnapshot`, `TailnetSelf` |
| `Sources/NetworkAdapters/TailnetNodeDriver.swift` | NetworkAdapters | The `TailnetNodeDriver` seam to the Go library, `TailnetAddress`, `TailnetStateKey` |
| `Sources/NetworkAdapters/TailnetNodeRuntime.swift` | NetworkAdapters (internal) | One owner of node state for each role. It projects snapshots and fans out updates |
| `Sources/NetworkAdapters/HostTailnet.swift` | NetworkAdapters | Host owner: sign-in, relay, verifier swap, `remoteAddressExtractor` |
| `Sources/NetworkAdapters/ClientTailnet.swift` | NetworkAdapters | Client owner: tier gate, sign-in, `dialTarget`, `revoke` |
| `Tests/NetworkAdaptersTests/FakeTailnetNodeDriver.swift` | test | Scripted fake of the driver seam |
| `Packages/VetroTailnet` (not in this sketch) | app-only local package | `GoTailnetNodeDriver` plus the Go `binaryTarget` |

### Data flow

1. The Go library emits status JSON. `GoTailnetNodeDriver` parses it into `TailnetBackendSnapshot` at the system edge.
2. `TailnetNodeRuntime` maps each snapshot through the pure `TailnetNodeState.project(_:)`. It is the one writer of the node state.
3. `HostTailnet` reads each state. On a change of node identity it calls `arbiter.setTailscaleLocalAPIClient`. The existing generation counters evict stale tailnet sessions.
4. A Client QUIC packet goes to a loopback UDP port, then through the Client node, the tailnet and the Host node.
5. The Host relay sends it from a loopback socket for each flow into the existing QUIC listener.
6. `remoteAddressExtractor` maps that loopback port back to the tailnet address `100.y`. The unchanged arbiter then runs `/whois` before Noise.

### Decisions

- Keep Direct QUIC and add a packet relay (fork 1). The arbiter, `HostQuicServer`, `ClientQuicTransport`, failover and rate profiles stay the same, per laziness-protocol.
- The relay reports the tailnet source address. The arbiter stays the one owner of the `/whois` gate, per separate-before-serializing-shared-state.
- The Go library owns the relay table. Swift asks it with the synchronous `tailnetSource(ofLoopbackPort:)`. No Swift copy of the table exists.
- The Host relay listens on the fixed port `TailnetRoute.vetroPort`. The node is Vetro-only, so no other process uses its ports. This removes F3 for tailnet routes.
- `TailnetRoute` carries the MagicDNS name. The tailnet domain comes from the same string, so the QR has one source of truth for it.
- `ClientTailnet` holds the tier gate. Each method that can open a socket awaits the gate first. Callers cannot forget it, per encode-lessons-in-structure.
- `TailnetNodeState` has seven cases. Each case maps to one user action. Key expiry becomes `signedOut(.keyExpired)`, not an eighth case.
- `HostTailnet` compares `stableNodeID` and `domain` only. A key renewal changes `keyExpiry` and does not evict sessions.
- The Go library never uploads logs and encrypts its state file with a Keychain key. The driver interface has no option for either, per boundary-discipline.

### Invariants in types

- `TailnetNodeName`, `TailnetDomain`, `TailnetRoute`, `TailnetLoginURL` and `TailnetAddress` validate in their initializers. Code inside trusts them.
- `TailnetNodeState.running` carries `TailnetSelf`. A route exists only while the node runs, through `pairingRoute`.
- `TailnetDriverError.peerNotFound` carries the route. `ClientTailnet` turns it into `hostNotInTailnet(expected:signedIn:)`.

### What the shape excludes

- No generic remote-provider protocol. Cloudflare sign-in has no adapter today. A shared seam with one adapter is hypothetical.
- No auth key in the QR and no key minting (F9).
- No Client check of the Host tailnet identity. The Noise key pin is the authentication. The tailnet is only a path.
- No dual QR grammar. The v2 decoder rejects `v=1`.

### Interface depth

- The driver interface has 10 members. It mirrors the C ABI at the system edge, so it is shallow on purpose. It has two adapters, the Go adapter and the fake.
- `HostTailnet` has 6 public members and one extractor property. It hides lifecycle, relay setup, verifier swaps and eviction.
- `ClientTailnet` has 5 public members. It hides the tier gate, a node start from the stored login, the wait for `running` and packet path setup.
- Callers still must know two facts. `serve` needs the bound QUIC port. `revoke` must run when Personal access ends.

### Pseudocode

`TailnetNodeState.project(_:)`:

```text
if snapshot.failure is set -> failed(failure)
noState, stopped           -> stopped
starting                   -> starting
needsLogin with URL        -> awaitingLogin(url)
needsLogin without URL     -> signedOut(hasExpiredKey ? keyExpired : notSignedIn)
needsMachineAuth           -> awaitingApproval
running with selfNode      -> running(selfNode)
running without selfNode   -> starting
```

`HostTailnet.follow(_:)`:

```text
next = state.runningSelf
if (next?.stableNodeID, next?.domain) == (verifiedNode?.stableNodeID, verifiedNode?.domain): return
verifiedNode = next
await servedArbiter?.setTailscaleLocalAPIClient(next.map { TailnetNodeVerifier(driver, $0) })
```

`HostTailnet.remoteAddress(of:driver:)`:

```text
if endpoint is 127.0.0.1:p and driver.tailnetSource(ofLoopbackPort: p) is s -> s.address
else -> TailscaleAddressClassifier.extractRemoteIPAddress(from: endpoint)
```

An unknown loopback port gives `127.0.0.1`. The arbiter then treats it as `.localNetwork`, as it does today.

`ClientTailnet.dialTarget(for:timeout:)`:

```text
guard await isRemoteRouteAllowed() else throw remoteRouteNotAllowed
try await runtime.ensureStarted()
switch await runtime.settledState(within: timeout)
  running(me):
    guard await isRemoteRouteAllowed() else throw remoteRouteNotAllowed
    port = try await driver.openPacketPath(to: route)
      on peerNotFound -> throw hostNotInTailnet(expected: route.domain, signedIn: me.domain)
    return TailnetDialTarget(route, port)
  signedOut(r) -> notSignedIn(r)
  awaitingLogin(u) -> awaitingLogin(u)
  awaitingApproval -> awaitingApproval
  failed(f) -> unavailable(f)
  starting, stopped -> timedOut
```

Go relay on the Host:

```text
ln = server.Listen("udp", ":47800")            // one net.Conn for each flow
for each flow c from 100.y:q:
    s = ListenUDP(127.0.0.1:0)
    table[s.port] = 100.y:q                    // before the first datagram
    copy c -> s.WriteTo(127.0.0.1:quicPort) and s.Read -> c.Write
    after 60 s idle: delete table[s.port], then close s
```

Go relay on the Client:

```text
c = server.Dial(ctx, "udp", "<node>.<tailnet>.ts.net:47800")
s = ListenUDP(127.0.0.1:0); return s.port
copy both ways, close after 60 s idle
```

C ABI of the Vetro-owned Go module:

```c
int64_t vt_node_new(const char *config_json);
int vt_node_start(int64_t node);
int vt_node_login_interactive(int64_t node);
int vt_node_next_event(int64_t node, int timeout_ms, char *buf, size_t cap);
int vt_node_whois(int64_t node, const char *addr, char *buf, size_t cap);
int vt_relay_listen(int64_t node, uint16_t tailnet_port, uint16_t loopback_port);
int vt_relay_source(int64_t node, uint16_t loopback_port, char *buf, size_t cap);
int vt_relay_dial(int64_t node, const char *fqdn, uint16_t port, uint16_t *loopback_port);
void vt_relay_close_all(int64_t node);
int vt_node_logout(int64_t node);
void vt_node_close(int64_t node);
```

The module sets `hostinfo.SetApp("vetro")`, a no-op `Logf` and `TS_NO_LOGS_NO_SUPPORT`. It uses an AES-GCM `ipn.StateStore` with the Keychain key in place of the plaintext `FileStore`.

### Pairing payload v2

```text
vetro://pair?v=2&k=<key>&p=<psk>&e=<expiry>&ep=lan://192.168.1.20:52311,ts://studio-vetro.tail1a2b3.ts.net&n=Studio
```

- `v=2` only. The decoder rejects `v=1`. No shipped reader of v1 exists.
- `ts://` now means `ts://<node>.<tailnet>.ts.net` with no port. IP literals and ports are not valid in v2.
- `lan://`, `cf://` and `cfq://` do not change. The 4096-character and 8-endpoint limits do not change.
- The example has approximately 230 characters. A Host that lists LAN, tailnet and Cloudflare stays under 300 characters.

### Migration after sign-off (expand, migrate, contract in one PR)

- Expand: this sketch.
- Migrate: replace `TransportRoute.tailscaleDirect(host:port:)` with `.tailnet(TailnetRoute)`. Move `HostSessionController`, `QRScannerAdapter`, `ClientRouteDialer` and Connection Check to the owners.
- Contract: delete `LoopbackTailscaleLocalAPIClient`, `SystemTailscaleLocalAPIClient`, `TailscaleLocalAPIDiscovery`, `TailscaleLocalAPIEndpoint`, `TailscaleLocalAPIParser`, `TailscaleSelfStatus` and `refreshTailscaleRoute`.
- Contract: rename `TailscaleLocalAPIClient` to `TailnetPeerVerifier` with `whois` only, and `setTailscaleLocalAPIClient` to `setTailnetPeerVerifier`.
- Keep: `TailscaleAddressClassifier`, `TailscalePeerIdentity`, `TailscalePeerPolicy`, the generation counters and the TLA+ invariants.
- Extend the TLA+ model with a `clientNodeRunning` variable. Add `clientTier = "free" => ~clientNodeRunning` to `FreeTierNeverDialsOrHoldsTailscale`.

## Synthesis decision

The caller skipped arena runners. I wrote and compared the candidates myself for each fork.
I judged depth in the terms of astack:codebase-design and screened each candidate against `design-red-flags.md`.

### Fork 1. Transport over the embedded node

| Candidate | Reuse | Latency and throughput | `/whois` gate | iOS suspension | Red flags |
|---|---|---|---|---|---|
| (a) Go relay from tsnet UDP to loopback QUIC | Full. QUIC, arbiter, failover and rate profile do not change | UDP only, one extra loopback hop. No netstack TCP | Unchanged. The relay reports `100.y` | Loopback sockets die. The next `dialTarget` opens new ones | None |
| (b) Dual-WSS lanes over tailnet TCP | Dual-WSS client and server | 12 Mbps cap is below F10 (22 to 45 Mbps), so throughput passes. TCP loss stalls the input lane. Tunnel profile is 45 fps | A new gate on the WSS accept path. New proof needed | Same socket loss, plus issue 21577 TCP stalls | Two ways for one task during migration |
| (c) NetworkExtension packet tunnel | Full, with OS routing | Kernel-like | Unchanged | Extension lives on | Needs NE targets on both sides. iOS allows one VPN, so it fights the Tailscale app |
| (d) quic-go inside the Go module | None | Unknown | Moves into Go | Same | Two QUIC stacks |

Base: (a). The deciding facts are input latency on loss and the unchanged gate, not throughput.

### Fork 2. Library shape

| Candidate | Interface | Fit |
|---|---|---|
| (i) Stock libtailscale and TailscaleKit | Wide C and Swift API, no packet API | Cannot carry fork 1 (a). No tags or releases. State file only, logs on by default |
| (ii) A fork of libtailscale with `ListenPacket` | Wide API plus our patch | Same width as (i), plus a fork to keep current |
| (iii) A Vetro-owned Go module on tsnet | 11 C functions | Exactly what Vetro needs. Owns logs, state store and relay |

Base: (iii). It is the deep option. Approximately 400 lines of Go hide tsnet, relay tables and log policy behind 11 functions.

### Fork 3. The Swift seam

| Candidate | What each caller learns | Red flags |
|---|---|---|
| (A) One wide `TailnetNode` protocol injected into the controller, arbiter, dialer and QR adapter | The whole node lifecycle and its order rules | Split ownership of node state. Information leakage of the lifecycle. Tier gate repeated in each caller |
| (B) Driver seam plus role owners `HostTailnet` and `ClientTailnet` | Host: sign in, serve, extractor. Client: sign in, dial, revoke | Driver protocol is public, so a caller can bypass an owner (importable internals) |
| (C) Embedded node behind `TailscaleLocalAPIClient` with `authURL` added to `TailscaleSelfStatus` | A polled string `backendState` | Stringly typed state. Login and relay still need more seams. Shallow |

Base: (B). Mapping to the existing seam: the owner installs a `TailnetNodeVerifier` through the existing `setTailscaleLocalAPIClient`. The arbiter does not change.

### Fork 4. Pairing payload v2

| Candidate | Shape | Red flags |
|---|---|---|
| (A) `ts://<node>.<tailnet>.ts.net`, fixed port | One route string holds node and tailnet | None |
| (B) `tn=<tailnet>` field plus `ts://<node>` | Two fields encode one route | Hand-synced fields with a cross-field rule |
| (C) `ts://100.x:port` plus `tn=<tailnet>` | IP and port, tailnet in a field | Stale port (F3). IP changes after a new login |
| (D) Binary CBOR payload | Compact | New codec for no size need |

Base: (A).

### Fork 5. System-app LocalAPI route

| Candidate | Effect |
|---|---|
| (a) Delete it in the same PR | One tailnet path. The arbiter seam loses `fetchSelfStatus` |
| (b) Keep it as a fallback | Two ways to reach a Host on the tailnet. Two dial paths on the Client. More tests |

Base: (a). v1.0 is not public, so no user loses a working path.

### Fork 6. Build entry of the Go artifact

| Candidate | `swift build` gates | Xcode Cloud | Self-builders |
|---|---|---|---|
| (a) `binaryTarget(url:checksum:)` in the root Package.swift | Every gate downloads and links the Go runtime | Resolves the URL | Get a prebuilt binary |
| (b) Script plus local `binaryTarget(path:)` | Every gate needs Go | Needs a Go install in `ci_post_clone.sh` | Need Go |
| (c) Separate local package `Packages/VetroTailnet` with `binaryTarget(url:checksum:)` and `GoTailnetNodeDriver`, referenced only by `project.yml` | No change. Gates use the fake | Resolves the URL | Get the pinned binary, or rebuild with a script and compare SHA-256 |

Base: (c). A GitHub Actions job builds the xcframework on a `tailnet-v*` tag with pinned Go and `-trimpath`. It attaches SLSA provenance, as ADR 0006 does for the Host.

## Tradeoffs accepted

- We accept a Vetro-owned Go module in exchange for a packet API, no log upload and an encrypted state store.
- We accept one extra loopback hop on each side in exchange for an unchanged QUIC path and an unchanged `/whois` gate.
- We accept a public driver protocol in exchange for an app-only Go package. A grep check in CI can keep callers out.
- We accept that the Client must sign in on the phone in exchange for no admin credential and no key in the QR (F9).
- We accept an app size growth of approximately 19 MiB on macOS and 25 MiB on iOS for each architecture (F7).
- We accept that a non-running node evicts every tailnet session in exchange for fail-closed behavior.
- We accept that the pairing ticket can expire during a phone sign-in. LAN pairing first covers the common case.
- We accept a fake in the NetworkAdapters test target only. App tests make their own copy until a test-support target exists.

## Alternatives considered

- Fork 1 (b), Dual-WSS over tailnet TCP. It works with stock libtailscale. It moves Tailscale to TCP, so input stalls on loss, and it needs a new gate.
- Fork 2 (i), stock libtailscale and TailscaleKit. It has no packet API and no releases, so it cannot carry fork 1 (a).
- Fork 3 (A), one wide node protocol. Each caller learns the lifecycle and repeats the tier gate.
- Fork 4 (B), a separate `tn=` field. Two fields then encode one route and must agree.
- Fork 5 (b), keep the system route as a fallback. It gives two ways to reach a Host and doubles the dial tests.
- Fork 6 (a), a root `binaryTarget`. Every SwiftPM gate and the fuzz job then download and link the Go runtime.

## Open questions and risks

### Fact

1. Does tsnet `Listen("udp")` give the remote `100.y:q` for each flow, and does `Dial("udp", fqdn)` resolve MagicDNS from the netmap?
2. With no stored login, does `tsnet.Server.Start` call the control server before `StartLoginInteractive`?
3. Does macOS 26 still need an `x86_64` slice for the Host?
4. Does Apple grant the user-assigned device name entitlement to Vetro? Without it the Client node is `iphone-vetro`, with `-1` suffixes.
5. Correction to F6. Go 1.27.4 is at `/opt/homebrew/bin/go` on this machine. The repository, CI and Xcode Cloud have no Go step.

### Empirical fork

1. Does QUIC through the relay add less than 3 ms p50 RTT? Does it carry 12 Mbps with 1 percent loss on a DERP path and a direct path? A miss reopens fork 1.
2. Does the Client node recover within 5 s after a 30 s lock when the owner restarts it on foreground (issue 21353)?
3. Does the backend state leave `Running` across Mac sleep and wake? A blip evicts sessions.
4. Does Network.framework QUIC probe past the 1280-byte tailnet MTU, and does it recover when the relay drops large datagrams?
5. Do two CI builds of the Go xcframework give the same SHA-256?
6. With an exit node in the Tailscale app on the phone, does the embedded node still find a direct path?

### Design fork

1. Pairing order when the phone has no tailnet login. (a) Pair on LAN first, then sign in. (b) Sign in first, then scan. Recommendation: (a), because it keeps the 120 s ticket.
2. Default Host peer policy for the embedded node. (a) Same login as the Host node. (b) Any online tailnet peer, as today. Recommendation: (a). Node sharing then needs an explicit login list.
3. Host "Sign out". (a) Log out and remove the node key. (b) Stop the node and keep the key. Recommendation: (a), and offer (b) as "Turn off remote access".

### Agent call

1. Fixed tailnet port `47800`. Any port works because the node is Vetro-only.
2. Encrypted state store with a Keychain key, in place of the 0600 plaintext file.
3. Relay limits: 60 s idle reap, 8 concurrent flows, and table delete before socket close.
4. The v2 decoder keeps ignoring unknown fields, as v1 does.
5. Move the fake to a test-support target when app tests need it.

### Human call

1. Can Vetro legally show the Tailscale name in "Sign in" text? The BSD clause 3 and the Terms need an answer from Tailscale.
2. Does the Tailscale Terms personal-use clause allow an app that embeds a node in the tailnet of each user?
3. Accept the app size growth in F7.
4. Approve an ADR that amends ADR 0002 D1 and records the first external binary dependency.
5. Approve the deletion of the system Tailscale route before v1.0.

## Next implementation step

Build the Go relay spike first. Measure empirical fork 1 on one Mac and one iPhone before any Swift body changes.
