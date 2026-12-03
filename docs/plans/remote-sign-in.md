---
plan: remote-sign-in
tier: standard
status: draft
home: repo
tracker: ["#31"]
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: none
reviewed: 2026-12-03
terms: [Host, Client, Pairing, Session, Transport Route, Dual-WSS, Entitlement Mode]
---

# Mac owners set up remote access by signing in once and scanning one QR

Today remote access needs the Tailscale app on both devices, or a hand-built Cloudflare Tunnel with pasted tokens.
This plan puts a Tailscale node inside Vetro Host and Vetro Client.
The Mac owner signs in once on the Mac, scans one QR with the phone, and controls the Mac from anywhere.
Cloudflare Tunnel gets the same flow in S3.

## Context

- The Host reads the LocalAPI of the system Tailscale app (`Sources/NetworkAdapters/TailscaleSystemLocalAPIClient.swift:7`). Direct QUIC needs OS routing to `100.x` on both devices.
- The QR is `vetro://pair?v=1` (`Sources/CryptoNoise/PairingPayload.swift:47-60`). Decode rejects each other version. A Pairing ticket lives 120 s and works once.
- A signed-in tailnet node cannot make an auth key for another device. Each auth-key path needs an admin credential. So the phone joins with its own sign-in.
- The libtailscale C API pipes each connection through a stream socket pair, so QUIC datagrams lose their limits. The Go `tsnet` package has `ListenPacket`.
- Userspace TCP upload measures 22 to 45 Mbps against 180 Mbps in kernel mode (Tailscale issue 20893). UDP through `tsnet` does not use that TCP path.
- `cloudflared tunnel login` gives a `cert.pem` for one zone. It creates tunnels and DNS routes. No source states its Access permission.
- No earlier attempt exists. A search of all branches for `tsnet`, `libtailscale` and `TailscaleKit` gives 0 hits.
- The cited facts are on branch `research/remote-sign-in-embedded-tailnet` in `docs/research/remote-sign-in-embedded-tailnet.md`.
- The design sketch is on branch `sketch/remote-sign-in`. Its types compile, and its rationale is `docs/research/remote-sign-in-sketch-rationale.md`.
- Proposed glossary terms. S1 adds them to `CONTEXT.md`:
  - **Tailnet Node**. The Tailscale node that Vetro runs inside the Host or Client process, named `<device>-vetro`. _Avoid_. VPN, Tailscale app. _Code_. `TailnetNode`.
  - **Remote Setup**. The Host flow that signs in to a remote provider, shows one Pairing QR, and shows each Client that joins. _Avoid_. onboarding wizard, sign-up.

### Host journey

1. The first Host launch with no remote route opens the Remote Setup window. The menu bar item "Set Up Remote Access" opens it again.
2. The window offers Tailscale first, with "private, no domain needed". Cloudflare Tunnel shows as "uses your own domain" and stays off until S3.
3. "Sign In" starts the Tailnet Node `<mac-name>-vetro` and opens the Tailscale sign-in page in the default browser.
4. While the browser is open, the window shows one line, "Finish sign-in in your browser", and a Cancel button.
5. When the tailnet needs device approval, the window shows one button that opens the admin console at that device.
6. When the node runs, the window shows the tailnet name, the node name and the QR at full size. A 120 s ring renews the QR.
7. When a phone joins, the window shows "iPhone 17 Pro joined as iphone-17-pro-vetro". The menu bar summary then shows the same peer.
8. Each blocking state shows one next action, such as Sign In, Approve or Retry, and never a raw error.

### Client journey

1. Add Host, then Scan. On the same Wi-Fi, the Client pairs over LAN at once, and the Mac shows in the lobby.
2. A card then offers "Reach macbook-pro from anywhere". A Personal user sees "Continue with Tailscale". A Free user sees the Personal offer and keeps the LAN pairing.
3. "Continue" shows a name field with the device model, such as `iPhone 17 Pro`. The node becomes `iphone-17-pro-vetro`.
4. The Tailscale sign-in page opens in an in-app browser sheet and closes by itself after sign-in.
5. On the same tailnet, the Client tests the tailnet route and shows "Ready on Wi-Fi and cellular".
6. On another tailnet, the Client names both tailnets and offers one action, "Use another account".
7. Away from the Mac Wi-Fi, the Client runs steps 3 to 5 first and then pairs over the tailnet. When sign-in takes longer than 120 s, the Client asks for one scan of the renewed QR.
8. Progress lines read "Contacting Tailscale" and "Finding a route". After 15 s, the line names the reason and offers Retry.
9. S2 adds "Approve on this Mac". The phone sends its sign-in URL over the LAN Session, and the Mac opens it in the Mac browser.

## Goal

Goal. A Mac owner signs in to Tailscale in Vetro Host, scans one QR, and controls the Mac over cellular with no Tailscale app.
Decision. Can Vetro make remote access a setup of two minutes with no separate VPN app, before v1.0 ships?
Done when. A Personal user with no Tailscale app reaches a cellular Session within 120 s of first Host launch. Today 0 `TailnetNode` symbols exist.

## Scope

- In. A Tailnet Node in the Host and the Client, Host sign-in, the Remote Setup window, Pairing QR v2 and the Client join flow.
- In. The `/whois` and peer policy gate for node peers, the build of the Go library, one ADR and the glossary terms.
- In. Cloudflare sign-in on the Host through the same Remote Setup window, as S3.
- Out. Control servers or tunnels that Comonad runs or pays for (ADR 0005 D2). The Cloud Pro relay stays in M4 (`#18`).
- Out. Tailscale auth keys, OAuth clients or API tokens that Vetro makes for the user.
- Out. A NetworkExtension packet tunnel or a system VPN profile.
- Out. Custom control servers such as Headscale.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Host and Client each run a Tailnet Node named `<device>-vetro`, and the Host signs in to Tailscale inside Vetro | Require the Tailscale app on each device | one-way | user R1 | plan |
| D2 | goal | The Host shows one QR with its Noise key and tailnet route. The Client scans it and joins the same tailnet with its own sign-in | A QR that carries a tailnet auth key | one-way | user R1 | plan |
| D3 | rule | Personal unlocks the Client Tailnet Node. The Host stays free in each tier | Gate the Host sign-in by tier | two-way | user R1 | plan |
| D4 | goal | Cloudflare Tunnel gets the same sign-in and scan flow in the Remote Setup window | Keep the Cloudflare paste form as the only setup | two-way | user R1 | plan |
| D5 | rule | The QR carries no tailnet auth key and no secret that lives past the 120 s Pairing ticket | Put a reusable auth key in the QR | one-way | default | plan |
| D6 | rule | The Client starts its node only after the Personal check passes, only in the foreground, and never from saved state on Free | Start the node at launch for each tier | two-way | default | plan |
| D7 | tech | Node names are lowercase DNS labels of 63 bytes or fewer that end in `-vetro`. The UI shows the name that Tailscale gives back | Let `tsnet` cut the name | two-way | default | plan |
| D8 | tech | Each node sets `TS_NO_LOGS_NO_SUPPORT` and keeps its state encrypted with a Keychain key in the app container | Send node logs to the Tailscale log service | two-way | default | plan |
| D9 | rule | The Host saves the Tailscale user who signed it in, and after each start allows only that user. Other users and tags need an opt-in | Allow each peer in the tailnet, the current unsaved default | two-way | default | plan |
| D10 | rule | The Client pairs over LAN first when it can, so the first success never waits on a sign-in | Block the pairing until the tailnet join ends | two-way | default | plan |
| D11 | tech | Pairing QR v2 replaces v1 with one grammar. The tailnet route is `ts://<node>.<tailnet>.ts.net`. Unknown fields are ignored, as in v1 | Keep v1 and v2 decoders side by side | one-way | default | sketch/remote-sign-in |
| D12 | tech | Direct QUIC stays. A Vetro Go relay sends `tsnet` UDP to a loopback socket for each flow and gives the real `100.y` peer to `/whois` | Dual-WSS over tailnet TCP, where TCP loss stalls input | one-way | default | sketch/remote-sign-in |
| D13 | tech | Local package `Packages/VetroTailnet` holds the Go module as a checksummed binary target. Only `project.yml` uses it, so root SwiftPM gates use a fake | A binary target in the root `Package.swift` | two-way | default | sketch/remote-sign-in |
| D14 | tech | The Tailnet Node replaces the system app route. S1 deletes `TailscaleSystemLocalAPIClient` and narrows the seam to `TailnetPeerVerifier` | Keep both Tailscale routes | one-way | default | sketch/remote-sign-in |
| D15 | tech | The Host relay listens on tailnet port 47800. The QR also holds the stable node ID, so a restart, new IP or rename needs no new Pairing | Save the `100.x` address and the loopback port | one-way | default | plan |
| D16 | rule | A Client node joins one tailnet at a time. A switch first names each Host that loses its remote route | One node for each tailnet on one phone | two-way | default | plan |
| D17 | rule | The QR carries the account name of the Host signer, so a Client on the wrong user or tailnet says which account to use before it dials | The Host sends a deny reason before Noise | one-way | default | plan |
| D18 | rule | In S2, "Approve on this Mac" opens a Client sign-in URL only for `https://login.tailscale.com`, after an owner click that names the node | Open each URL that a paired Client sends | two-way | default | plan |

## Domain and effects

```domain
context Transport
agg  TailnetNode @ Sources/TransportCore/TailnetNodeState.swift: TailnetNodeState
inv  TN1 TailnetNode: a Client node never runs while the Client tier is Free
inv  TN2 TailnetNode: a flow from the relay ingress reaches Noise only after whois and the saved signer policy pass
inv  TN3 TailnetNode: the Pairing QR never carries a tailnet auth key
inv  TN4 TailnetNode: a Host sign-in as another user ends each tailnet Session of the old identity
cap  TailnetNodeDriver [network, fs-write] @ Sources/NetworkAdapters/TailnetNodeDriver.swift: start(write), status(read), whois(read), logout(write)
step decodePairingURI : string -> PairingPayload
step nodeName : string -> string
step classifyRelayFlow : string -> string
law  L1 TN1 a Free Client never runs the node   check: tla TailscaleTransportSafety.FreeNeverRunsNode
law  L2 TN2 relay flows never take the LAN branch   check: tla TailscaleTransportSafety.RelayIngressNeverLAN
law  L3 TN3 the v2 QR encoder emits no auth key field   check: prop pairing-v2-grammar
law  L4 TN4 a re-auth evicts old tailnet Sessions   check: tla TailscaleTransportSafety.ReauthEvictsOldSessions
rung R4
```

## Sessions

### S1 A Host signs in to Tailscale and a Client joins its tailnet from one QR

State. now
Depends on. None.
Exit.
- Given two Tailnet Nodes on a local test control plane, when the Client scans the Host QR, then Pairing completes over the tailnet route.
- Given a peer of another user, or a relay flow with no tailnet address, when it dials, then the Host rejects it before Noise.
- Given a Host restart with a new tailnet IP, when the Client reconnects, then it reaches the Host with 0 new Pairings.
- Given a Free Client, or a Client that drops to Free, when it scans or opens, then it runs 0 node sockets.
- Given a `v=1` QR, when the Client scans it, then the Client shows "Update Vetro on this Mac" and pairs nothing.
- Given a ticket used over LAN, when it comes again over the relay, then the Host refuses it as a replay.
- Given each node state on the Host and the Client, when it shows, then the window shows exactly one next action.
Proof. `swift test -Xswiftc -warnings-as-errors --filter 'Tailnet|PairingPayload'`
Baseline. 0 tests match `Tailnet` or `PairingPayloadV2` on trunk, and 210 Swift tests pass.

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Remove the system app client and narrow the LocalAPI seam to `TailnetPeerVerifier` | W1 | b | Sources/NetworkAdapters/TailscaleSystemLocalAPIClient.swift, Sources/NetworkAdapters/TailscaleLocalAPIClient.swift, apps/HostMac/VetroHostApp.swift#localAPIClient | D14 | `SystemTailscaleLocalAPIClient` has no file, and each caller, also the app, uses `TailnetPeerVerifier` | `xcodebuild build -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS'` | report |
| 2 | Build the Go relay on `tsnet` first and measure it, then add the reproducible xcframework build | W1 | a | Packages/VetroTailnet/, scripts/build-tailnet-xcframework.sh, .github/workflows/, apps/ci_scripts/ | D8, D12, D13 | The relay adds under 3 ms p50 RTT at 12 Mbps with 1 percent loss, and two builds give one checksum | `scripts/build-tailnet-xcframework.sh --verify` | report |
| 3 | Replace the Pairing QR grammar with v2 | W1 | c | Sources/CryptoNoise/PairingPayload.swift#decodePairingURI, Sources/VetroFuzz/ | D5, D11, D15, D17 | A v1 URI fails, the encoder emits no auth key field, and 25,000 fuzz runs pass | `swift test -Xswiftc -warnings-as-errors --filter PairingPayload` | approve one-way |
| 4 | Extend the Tailscale model with relay ingress, re-auth, node tier and node start | W1 | f | formal/TailscaleTransportSafety.tla, formal/TailscaleTransportSafety.cfg, formal/TransportFailoverSafety.tla | D6, D9, D12 | Each new invariant holds, and each named mutation breaks it | `astack check proof` | report |
| 5 | Add the node state model, node names, the driver seam and a fake driver | W2 | b | Sources/TransportCore/TailnetNodeState.swift, Sources/TransportCore/TailnetRoute.swift#nodeName, Sources/NetworkAdapters/TailnetNodeDriver.swift, Tests/NetworkAdaptersTests/ | D6, D7 | Random Unicode names give a DNS label of 63 bytes or fewer that ends in `-vetro` | `swift test -Xswiftc -warnings-as-errors --filter TailnetNode` | report |
| 6 | Bind the Go module to the driver seam and run the relay in `HostTailnet` | W3 | integrator | project.yml, Packages/VetroTailnet/, Sources/NetworkAdapters/HostTailnet.swift#classifyRelayFlow, Sources/NetworkAdapters/TailnetNodeRuntime.swift, Sources/NetworkAdapters/HostQuicServer.swift | D8, D12, D13, D15 | Two nodes carry 10,000 QUIC frames with 0 loss. A flow on an unknown relay port fails before Noise. The Client dials by node ID. State on disk is ciphertext, and 0 requests go to the log service | `swift test --package-path Packages/VetroTailnet -Xswiftc -warnings-as-errors` | report |
| 7 | Gate node peers with `/whois`, the saved signer policy and re-auth eviction | W3 | b | Sources/NetworkAdapters/HostSessionArbiter+Tailscale.swift, Sources/TransportCore/AccessPolicy.swift | D9 | After a restart, a peer of another user fails before Noise, and a re-auth ends each tailnet Session | `swift test -Xswiftc -warnings-as-errors --filter TailnetPolicy` | report |
| 8 | Add the Host Remote Setup window with sign-in, approval and QR states | W4 | c | apps/HostMac/UI/, apps/HostMac/State/HostSessionController+Tailscale.swift, apps/HostMac/VetroHostApp.swift | D1, D2, D4 | Each node state renders one next action in a snapshot test | `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS' -parallel-testing-enabled NO` | approve ui |
| 9 | Add the Client join flow with LAN first, node sign-in and account match | W4 | d | Sources/NetworkAdapters/ClientTailnet.swift, apps/ClientApple/Pairing/, apps/ClientApple/UI/PairingSheetView.swift, apps/ClientApple/State/ | D3, D6, D10, D16, D17 | Free opens 0 node sockets, 0 OS sockets go to `100.64/10`, and a wrong account names the signer account | `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -parallel-testing-enabled NO` | approve ui |
| 10 | Record ADR 0008, the glossary terms and the self-build Go steps | W4 | e | docs/adr/, CONTEXT.md, docs/self-building.md, docs/reference/ | D1, D2, D11, D12, D13, D14, D15 | `astack check adr --base main` passes | `astack check adr --base main` | report |

### S2 Remote Setup handles approval, expiry, renames, sign-out and the device walk

State. next
Depends on. S1.
Exit.
- Given a sign-in URL from a paired phone, when the Host gets it, then the Host opens only a `login.tailscale.com` URL after an owner click.
- Given a node key that expires during a Session, when it expires, then the next route takes over and 0 Pairings go away.
- Given a rename of the Host node, when the Client reconnects, then it reaches the Host with no new Pairing.
- Given "Sign Out" on the Host or the Client, when it ends, then tailnet Sessions close, node state goes away, and LAN routes stay.
- Given "Use another account" on a Client, when it starts, then the Client first names each Host that loses its remote route.
- Given a physical Mac and iPhone with no Tailscale app, when a new user runs Remote Setup, then a cellular Session starts within 120 s.
- Given a TestFlight external build with the Client node, when the owner sends it to Beta App Review, then the review passes.
Proof. `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -parallel-testing-enabled NO`

### S3 A Host signs in to Cloudflare and makes its own tunnel from Remote Setup

State. later
Depends on. S2.
Exit.
- Given a Host signed in to Cloudflare, when Remote Setup ends, then the QR holds a `cf://` route. The Client reaches the Host through Access.
Fog. The sign-in method, `cloudflared tunnel login` or an OAuth client of Comonad at Cloudflare. Also whether the `cert.pem` token can create an Access app. The round after S1 asks it.

## How each step runs

- Step 2 runs first in W1. Its numbers can reopen D12 before any Swift body lands.
- Steps 2, 5, 6 and 7 test against the in-process `testcontrol` package of Tailscale, so tests need no Tailscale account.
- The S2 device walk and the Beta App Review need a real tailnet, owner devices and App Store Connect. These are owner gates.
- The S2 walk also locks the phone for 60 s, then measures Ready within 3 s. It runs once with the system Tailscale VPN on.

## Proof

- On a physical Mac and iPhone with no Tailscale app, a Personal user reaches a cellular Session within 120 s of first Host launch. Attach a screen recording to the S2 PR.
- `swift test -Xswiftc -warnings-as-errors`, `astack check proof` and the `VetroHost` and `VetroClient` `xcodebuild test` runs pass on the session branch.

## Premises

- P1. The Go relay on `tsnet` UDP adds under 3 ms p50 RTT and carries 12 Mbps with 1 percent loss. Its p95 stays within 2 ms of direct loopback QUIC. Falsifier. The S1 step 2 measurement misses a number, which reopens D12.
- P2. App Review accepts an iOS app that runs a Tailnet Node with no VPN entitlement. Falsifier. Beta App Review in S2 rejects the Client under Guideline 5.4 or 2.5.
- P3. A Tailnet Node works on an iPhone where the Tailscale app VPN is on. Falsifier. The S2 device walk fails to dial with the system VPN on.
- P4. The Client node runs again within 3 s after the app returns to the foreground. Falsifier. The S2 walk measures more than 3 s, or Tailscale issue 21353 shows on iOS 26.
- P5. Tailscale accepts the wording "Sign in with Tailscale" in a third-party app. Falsifier. Tailscale asks for other wording or no logo.

## Risks

- The Go library adds approximately 19 MiB on macOS and 25 MiB on iOS for each architecture. CI and Xcode Cloud have no Go step today.
- The tailnet MTU is 1280 bytes. QUIC through the relay must fit it, and a Mac sleep can blip the node out of `Running`.
- Node keys expire after 180 days by default. S2 shows the date and a Renew action.
- A tailnet with device approval holds each new node until an admin approves it. The Host and Client show "Waiting for approval", not Retry.
- Beta builds exist, Host `v0.2.0-beta.1` and a TestFlight Client. An old Client cannot read a v2 QR, so beta users must update both apps.
- S1 removes the system app route before Beta App Review in S2 tests premise P2.

## Gates

- attack the premise. n/a. The recall run found no failed attempt to count.
- interrogate. fail. Seven questions for the owner stay open. Each of the 18 properties from the S6 review now has a check in S1 or S2.

## Unresolved questions

1. Is block B10 of `vetro-v1` in M3, before the B06 release, the home for this plan? Recommended. Yes. After v1.0 ships, QR v2 and the route change need two QR grammars (principle outcome-oriented-execution). Rejected. Ship v1.0 first with a v1 decoder and the system app route. Blocks. S1.
2. Does Direct QUIC stay over the node through a Vetro Go relay, for approximately 25 MiB more on iOS? Recommended. Yes. It keeps one QUIC stack and `/whois` on the real peer (principle redesign-from-first-principles). Rejected. Dual-WSS over tailnet TCP, where TCP loss stalls input. Settles. D12, D13. Blocks. S1.
3. Does the Tailnet Node replace the system Tailscale app route? Recommended. Yes. No user has a shipped pairing, and two routes give one Mac two tailnet names (principle subtract-before-you-add). Rejected. Keep both routes and the LocalAPI discovery code. Settles. D1, D14.
4. Does QR v2 replace v1 with one grammar that holds the MagicDNS route, the node ID and the signer account, and no auth key? Recommended. Yes. ADR 0007 rejected a dual grammar before v1.0, and a node ID survives a rename (principle type-system-discipline). Rejected. A v1 decoder beside v2, or a saved `100.x` address. Settles. D2, D5, D11, D15, D17. Blocks. S1.
5. Will you ask Tailscale before S1 merges about the brand text, the logo and the personal-use term for an embedded node? Recommended. Yes. Only Tailscale can answer, and S1 says "Sign in to your tailnet" with no logo until then (principle never-block-on-the-human). Rejected. Ship the brand text with no answer.
6. Does S2 add "Approve on this Mac" with an owner click and a strict URL check? Recommended. Yes. The owner is at the Mac during setup, and the click names the node that asks (principle experience-first). Rejected. Leave the phone sign-in as the only path. Settles. D18. Blocks. S2.
7. Do the defaults D6, D7, D8, D9, D10 and D16 stay as written? Recommended. Yes. Each is cheap to change, and each row names its evidence (principle never-block-on-the-human). Rejected. The Rejected cell of each row. Settles. D6, D7, D8, D9, D10, D16.
