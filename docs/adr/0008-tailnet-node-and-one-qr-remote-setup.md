# 0008. Host and Client run their own Tailnet Node and pair remote access from one QR

Status: Accepted
Date: 2026-12-03
Ticket: #31
Supersedes: none
Amends: none
Amended by: 0010, 0014

## Context

The Tailscale Transport Route reads the LocalAPI of the system Tailscale app (`Sources/NetworkAdapters/TailscaleSystemLocalAPIClient.swift`). Direct QUIC then needs OS routing to a `100.x` address, so both devices need the Tailscale app.

A signed-in tailnet node cannot make an auth key for another device. Each auth-key path needs a credential that a tailnet admin makes first. So each device must sign in itself.

The libtailscale C API pipes each connection through a stream socket pair, so QUIC datagrams lose their limits. The Go `tsnet` package can send and receive UDP on the tailnet address. Userspace TCP in `tsnet` measures 22 to 45 Mbps of upload in Tailscale issue 20893.

The Pairing QR is `vetro://pair?v=1`, and v1.0 is not public yet. Only beta builds read v1 today.

## Decisions

### D1. Host and Client each run a Vetro Tailnet Node, and the system Tailscale app route goes away

Vetro Host and Vetro Client each start a Tailnet Node named `<device>-vetro` inside the app process. The Host signs in to Tailscale in its Remote Setup window, and the Client signs in from its join flow. `SystemTailscaleLocalAPIClient` goes away after the node route works. The Client node runs only on the Personal tier, only in the foreground, and never from saved state on Free.

### D2. Pairing QR v2 holds the Host route and identity and never holds a tailnet credential

QR v2 replaces v1 with one grammar. Its tailnet route is `ts://<node>.<tailnet>.ts.net`, and it also holds the stable node ID of the Host and the account name of the Host signer. The Host relay listens on tailnet port 47800, so a restart, a new IP or a rename needs no new Pairing. The QR holds no tailnet auth key and no secret that lives past the 120 s Pairing ticket. The decoder ignores unknown fields, as v1 does.

### D3. Direct QUIC runs over the Tailnet Node through a Vetro datagram relay

A Vetro Go relay receives `tsnet` UDP on port 47800 and sends each flow to a loopback-only QUIC listener. That listener shares the session arbiter with the LAN listener. The relay gives the real `100.y` peer address to `/whois`. Each flow from the relay is a tailnet flow by its listener, so it never takes the LAN branch. The Host saves the Tailscale user who signed it in. After each start, it allows only that user until the owner opts in to others. A sign-in as another user ends each tailnet Session of the old identity.

> Note 2026-12-04: `TestRelayAddsUnderThreeMillisecondsP50AtTwelveMbpsWithOnePercentLoss` in `Packages/VetroTailnet/go/relay/measure_test.go` measured the relay on 2026-12-04.
> The test sends 12 Mbps of 1200-byte datagrams with 1 percent random loss at the sender. Two nodes of the in-process test control plane carry them.
> In the 10 s run, the relay route gave p50 301.25 µs and p95 577.667 µs at 11.89 Mbps. Loopback UDP gave p50 139.209 µs and p95 254.375 µs.
> So the relay route added 162.041 µs to p50 and 323.292 µs to p95. The relay alone added 105.625 µs to p50 over direct `tsnet` UDP.
> In the 2 s run with the Go race detector, the relay route gave p50 1.099125 ms and p95 3.183292 ms. Direct `tsnet` UDP gave p50 1.067042 ms in that run.
> That run added 918.791 µs to p50 and 2.578376 ms to p95 over loopback UDP. Both runs stay under the 3 ms limit of the test on the added p50.

> Note 2026-12-06: that test now lives in `Packages/VetroTailnet/go/relay/measure_perf_test.go`. It runs only with the `relayperf` build tag, in the job of `.github/workflows/relay-perf.yml`.

### D4. A local Swift package holds the Go module as a checksummed binary target

`Packages/VetroTailnet` holds a small Vetro Go module on `tsnet` and exposes it as a `binaryTarget` with a checksum. Only `project.yml` links it into the apps. The root `Package.swift` gates use a fake driver and need no Go toolchain. CI builds the xcframework reproducibly, and self-builders can rebuild it and compare the SHA-256. Each node sets `TS_NO_LOGS_NO_SUPPORT` and keeps its state encrypted with a Keychain key.

## Domain and effects

Terms. Tailnet Node, Remote Setup, Pairing, Transport Route, Host, Client

```domain
context Transport
agg  TailnetNode @ Sources/TransportCore/TailnetNodeState.swift: TailnetNodeState
inv  TN2 TailnetNode: a flow from the relay ingress reaches Noise only after whois and the saved signer policy pass
inv  TN3 TailnetNode: the Pairing QR never carries a tailnet auth key
inv  TN4 TailnetNode: a Host sign-in as another user ends each tailnet Session of the old identity
cap  TailnetNodeDriver [network, fs-write] @ Sources/NetworkAdapters/TailnetNodeDriver.swift: start(write), status(read), whois(read), ping(read), logout(write)
step decodePairingURI : string -> PairingPayload
step nodeName : string -> string
step classifyRelayFlow : string -> string
law  L2 TN2 relay flows never take the LAN branch   check: tla TailscaleTransportSafety.RelayIngressNeverLAN
law  L3 TN3 the v2 payload type has no auth key field   check: tsc
law  L4 TN4 a re-auth evicts old tailnet Sessions   check: tla TailscaleTransportSafety.ReauthEvictsOldSessions
rung R4
```

## Consequences

- A Mac owner signs in once on the Mac and scans one QR. Neither device needs the Tailscale app.
- Each Vetro device shows in the tailnet admin console as `<device>-vetro`, and a Mac with the Tailscale app shows twice.
- The `/whois` gate and Noise stay on every tailnet flow, as ADR 0001 D1 and ADR 0002 D2 require.
- The apps grow by approximately 19 MiB on macOS and 25 MiB on iOS for each architecture. CI and Xcode Cloud need a Go step.
- Beta users must update the Host and the Client together, because an old Client cannot read a v2 QR.
- Node keys expire after 180 days by default, so the Host and Client must show the date and a Renew action.

## Alternatives considered

- Keep the system Tailscale app route. Rejected because each device then needs the Tailscale app, and one Mac has two tailnet names.
- Run Dual-WSS over tailnet TCP. Rejected because TCP loss stalls input, and the WebSocket path needs a new `/whois` gate.
- Use the stock libtailscale C API and its Swift package. Rejected because it has no datagram API and no releases.
- Put a tailnet auth key in the QR so the phone skips its sign-in. Rejected because the key outlives the 120 s ticket, and only an admin credential can make it.
- Keep a v1 decoder beside v2. Rejected because ADR 0007 D2 rejected two grammars before v1.0.
- Run a NetworkExtension packet tunnel. Rejected because iOS allows one VPN at a time, and it adds a VPN profile and App Review risk.
