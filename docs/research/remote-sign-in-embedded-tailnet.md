# Embedded Tailnet and Cloudflare Sign-In Facts

This document records primary-source facts for two planned Host features. The first is an embedded Tailscale node with a pairing QR. The second is a Cloudflare sign-in that creates a Tunnel.

- Date of check: 2026-12-03.
- Pinned source trees:
  - `libtailscale` at commit `0f16785d72f382a7cc645cd4b79632bd95e6839c` (2026-11-05). Link prefix `LT` below is `https://github.com/tailscale/libtailscale/blob/0f16785d72f382a7cc645cd4b79632bd95e6839c`.
  - `tailscale` at tag `v1.104.5`, the version that `libtailscale/go.mod` line 7 pins. Link prefix `TS` below is `https://github.com/tailscale/tailscale/blob/v1.104.5`.
  - `cloudflared` at commit `4ea9935a4e7c44b7c8ee8f3780441d40cd741a73` (tag `2026.12.0`). Link prefix `CF` below is `https://github.com/cloudflare/cloudflared/blob/4ea9935a4e7c44b7c8ee8f3780441d40cd741a73`.
- Labels:
  - **Inference** marks a conclusion from source code that the owner does not state.
  - **UNCONFIRMED** marks a claim with no primary source found.
  - **Measured** marks a value from a local build in this research.

## Summary

| # | Question | Key answer | Strongest source |
|---|---|---|---|
| 1 | libtailscale and TailscaleKit | BSD-3-Clause. macOS, iOS, and iPadOS frameworks build from Go with `make`. No tags, no releases, no `Package.swift`. TCP dial, listen, SOCKS5 proxy, LocalAPI. | `LT/swift/README.md` lines 15-35 |
| 2 | Interactive login | With no auth key, the node enters `NeedsLogin` and publishes `AuthURL` and `BrowseToURL`. State is a plaintext file at `Dir/tailscaled.state`. | `TS/tsnet/tsnet.go` lines 1008-1017, 965-971 |
| 3 | Second device join | A node cannot mint an auth key. Every key path needs an admin-created credential. The phone must do its own login, or use node sharing. | `TS/ipn/localapi/localapi.go` lines 71-97 |
| 4 | UDP and QUIC | tsnet has `ListenPacket`. The libtailscale C API pipes each connection through a stream socketpair. Network.framework cannot reach the userspace stack directly. | `TS/tsnet/tsnet.go` lines 1392-1442, `LT/fd_other.go` lines 18-22 |
| 5 | Coexistence | Yes, by **Inference** from source. The embedded node ignores the system Tailscale `utun` interface. One App Store app states "no VPN permission required". | `TS/net/netmon/state.go` lines 562-607 |
| 6 | App Store | One shipped app embeds a libtailscale fork. Guideline 5.4 applies to apps that offer VPN services through `NEVPNManager`. | NovaScale App Store listing, Guideline 5.4 |
| 7 | Cloudflare | `cert.pem` holds an account API token and one zone ID. It creates tunnels and DNS routes. Self-managed OAuth with PKCE now exists for third-party apps. | `CF/credentials/origin_cert.go` lines 22-27 |
| 8 | Terms and brand | No public brand guideline found. The Terms limit use to personal or internal business purposes. The BSD license grants no endorsement right. | tailscale.com/terms §2.1, §2.3 |

## 1. libtailscale and TailscaleKit

### License

- The repository license is BSD 3-Clause. Source: `LT/LICENSE` lines 1-18.
- Clause 3 forbids the use of the copyright holder name to endorse or promote derived products without written permission. Source: `LT/LICENSE` lines 16-18.
- The GitHub API reports the SPDX ID `BSD-3-Clause`. Source: `https://api.github.com/repos/tailscale/libtailscale`.

### Supported platforms

- The Xcode project sets `IPHONEOS_DEPLOYMENT_TARGET = 18.1` and `MACOSX_DEPLOYMENT_TARGET = 15.0`. Source: `LT/swift/TailscaleKit.xcodeproj/project.pbxproj` lines 478 and 488.
- The iOS targets set `TARGETED_DEVICE_FAMILY = "1,2,7"`. This value includes iPhone and iPad. Source: `LT/swift/TailscaleKit.xcodeproj/project.pbxproj` line 1006.
- Only the `Listener` actor needs iOS 18 or macOS 15. The rest of TailscaleKit builds at iOS 17 and macOS 14. Source: `LT/swift/TailscaleKit/Listener.swift` line 9, commit `https://github.com/tailscale/libtailscale/commit/8564835771c5fef6e5a99ad14eae5d6a6a81d640`.
- The iOS C archive compiles with `-mios-version-min=12.0`. Source: `LT/swift/script/clangwrap-ios.sh` line 14.
- The macOS C archive default target is macOS 15.0. The environment can override it. Source: `LT/Makefile` lines 12-19.
- No tvOS or Mac Catalyst scheme exists in the project. Source: scheme list under `LT/swift/TailscaleKit.xcodeproj/xcshareddata/xcschemes/`.

### Build

- The library is Go code built with `go build -buildmode=c-archive`. Source: `LT/README.md` lines 10-24.
- `make ios`, `make ios-sim`, `make macos`, and `make ios-fat` build `TailscaleKit.framework`. `ios-fat` makes an `xcframework` with device and simulator slices. Source: `LT/swift/Makefile` lines 16-60.
- The device framework has no simulator slices and "is suitable for app-store submissions". Source: `LT/swift/README.md` lines 30-33.
- "The frameworks are not signed and must be signed when they are embedded." Source: `LT/swift/README.md` line 35.
- The module needs Go 1.27.3 or later. Source: `LT/go.mod` line 3.
- The repository has no `Package.swift`. A SwiftPM consumer must wrap the built `xcframework` as a binary target. Source: file listing of `LT/` at the pinned commit. The SwiftPM step is an **Inference**.
- Xcode Cloud images include Homebrew. A `ci_scripts` custom script can install tools such as Go. Source: `https://developer.apple.com/documentation/xcode/making-dependencies-available-to-xcode-cloud`.

### Size per architecture (Measured)

I built a minimal Go program that imports `tailscale.com/tsnet` v1.104.5 and calls `Up`. I did not build libtailscale itself. libtailscale adds a thin cgo layer over the same tsnet code. Go 1.27.4, Xcode iPhoneOS 27.2 SDK.

| Output | Flags | Size |
|---|---|---|
| `darwin/arm64` C archive | `-buildmode=c-archive`, with DWARF, as `LT/Makefile` lines 32-33 | 52.0 MiB |
| `darwin/amd64` C archive | same | 50.6 MiB |
| `ios/arm64` C archive | `-ldflags -w`, as `LT/Makefile` lines 35-38 | 24.8 MiB (8.4 MiB gzip) |
| `darwin/arm64` linked executable | `-ldflags '-s -w'` | 19.2 MiB |

- The linked executable is the closest proxy for the per-architecture increase of an app binary. **Inference**.
- App Store download size after thinning and compression: **UNCONFIRMED**. I did not measure it.

### Release state

- The repository has zero GitHub releases and zero tags. Source: `https://api.github.com/repos/tailscale/libtailscale/releases` and `/tags`, both empty on 2026-12-03.
- Commit `d1dc45d` set the Ruby, Python, and source package versions to 0.2.0. It did not version TailscaleKit. Source: `https://github.com/tailscale/libtailscale/commit/d1dc45d039edb7759ecbee6ba2aea0c4bca884b8`.
- Security bulletin TS-2026-012 (2026-10-13) fixed wrong file descriptor attribution in the listener path. TailscaleKit users must rebuild from current source. Source: `https://tailscale.com/security-bulletins`.
- The Swift CI workflow runs on `macos-15` with Go "1.24". The module needs Go 1.27.3. Source: `LT/.github/workflows/swift.yml` lines 8 and 15. A CI mismatch is an **Inference**.
- The Rust rewrite `tailscale-rs` is "preview, experimental". Its README lists iOS as unsupported. Source: `https://github.com/tailscale/tailscale-rs/blob/main/README.md`, sections "Platform Support" and "Unsupported".

### Swift API surface

| Need | API | Source |
|---|---|---|
| Node start | `TailscaleNode(config:logger:)` calls `tailscale_start` | `LT/swift/TailscaleKit/TailscaleNode.swift` lines 62-93 |
| Hostname, state path, auth key, control URL, ephemeral | `Configuration(hostName:path:authKey:controlURL:ephemeral:)` | `TailscaleNode.swift` lines 10-30 |
| Wait for login | `up()` blocks until the node runs. It runs off the actor since commit `61e8513`. | `TailscaleNode.swift` lines 125-139 |
| Interactive auth | Leave `authKey` nil. Watch the IPN bus for `BrowseToURL`. | `LT/swift/README.md` lines 63-65, `LocalAPI/Types.swift` line 51 |
| Status | `statusJSON()` returns `ipnstate.Status` through the in-memory LocalAPI | `TailscaleNode.swift` lines 141-165 |
| Addresses | `addrs()` returns the IPv4 and IPv6 tailnet addresses | `TailscaleNode.swift` lines 192-209 |
| Listen | `Listener(tailscale:proto:address:)` and `accept(timeout:)` | `LT/swift/TailscaleKit/Listener.swift` lines 9-80 |
| Dial | `OutgoingConnection(...)` and `connect()` | `LT/swift/TailscaleKit/OutgoingConnection.swift` lines 31-77 |
| Receive on dial | Not available. `OutgoingConnection` has `send` only. The C API fd is bidirectional. | `OutgoingConnection.swift` lines 96-111, `LT/tailscale.h` lines 78-82 |
| URLSession proxy | `URLSessionConfiguration.tailscaleSession(_:)` sets a SOCKSv5 `ProxyConfiguration` | `LT/swift/TailscaleKit/URLSession+Tailscale.swift` lines 17-40 |
| UDP | `NetProtocol.udp` exists. See section 4 for the stream limit. | `TailscaleNode.swift` lines 33-36 |
| Funnel | `tailscale_enable_funnel_to_localhost_plaintext_http1` in C only | `LT/tailscale.h` lines 194-208 |

### Known limits on iOS

- No NetworkExtension entitlement is necessary. The sample app uses only App Sandbox and network client and server keys. Source: `LT/swift/Examples/TailscaleKitHello/HelloFromTailscale/HelloFromTailscale.entitlements`.
- The project says tsnet uses "an entirely userspace IP address". Source: `LT/tailscale.h` lines 5-8.
- iOS reclaims the loopback TCP listener of a suspended app. The cached loopback address then stays stale. Source: commit `https://github.com/tailscale/libtailscale/commit/80771313ac4127973677c993889fe215abcf1fbd`.
- Open issue #21353 reports that libtailscale "never recovers" after a device lock of about 30 s. Source: `https://github.com/tailscale/tailscale/issues/21353` (open on 2026-12-03).
- Apple says a suspended app runs no code, and the system can reclaim socket resources. Source: `https://developer.apple.com/library/archive/technotes/tn2277/_index.html`, "Introduction".
- Memory use of an embedded node on iOS: **UNCONFIRMED**. No primary source gives a number. The 50 MB Network Extension limit does not apply to an in-app node. **Inference**.

## 2. tsnet interactive login

### Login URL

- With no auth key, `doInit` calls `StartLoginInteractive` when the state is `NeedsLogin`. Source: `TS/tsnet/tsnet.go` lines 1008-1017.
- `printAuthURLLoop` reads `AuthURL` from status every 5 s and logs it. Source: `TS/tsnet/tsnet.go` lines 1163-1196.
- `ipnstate.Status.AuthURL` is the "current URL provided by control to authorize client". Source: `TS/ipn/ipnstate/ipnstate.go` line 48.
- `ipn.Notify.BrowseToURL` means "UI should open a browser right now". Source: `TS/ipn/backend.go` line 422.
- `Up` blocks until the state is `Running`. It does not return an error on `NeedsLogin` or `NeedsMachineAuth`. Source: `TS/tsnet/tsnet.go` lines 571-633.
- The login URL can complete on another device. The Apple TV guide shows a QR or URL to open "on a phone or a computer". Source: `https://tailscale.com/docs/install/appletv`.
- The tsnet guide says the start call creates and shows an authentication URL. Source: `https://tailscale.com/kb/1244/tsnet`.

### Node key expiry

- The default key expiry is 180 days. The admin can set 1 to 180 days. Source: `https://tailscale.com/kb/1028/key-expiry`.
- An admin can disable key expiry per device on all plans. Source: same page.
- A tagged device has key expiry disabled by default. Source: same page.
- After expiry, connections stop until the device logs in again. Source: same page.

### Device approval

- Device approval is available on all plans. An Owner, Admin, or IT admin approves a device. Source: `https://tailscale.com/kb/1099/device-approval`.
- A device that waits for approval cannot send or receive tailnet traffic. Source: same page.
- A pre-approved auth key skips the approval step. Source: same page.
- The TailscaleKit sample says a node waits in `NeedsMachineAuth` until an admin approves it. Source: `LT/swift/Examples/TailscaleKitHello/README.md` lines 27-28.

### Node name and MagicDNS

- tsnet sends `Hostname` to control. With no value, it uses the binary name. Source: `TS/tsnet/tsnet.go` lines 246-248.
- `SanitizeHostname` trims `.local`, `.localdomain`, and `.lan`. It lowercases, maps separators to hyphens, and cuts at 63 bytes. Source: `TS/util/dnsname/dnsname.go` lines 164-240.
- The cut applies to the full string that the app sends. A long Mac name can lose `-vetro`. **Inference** from the 63-byte rule above.
- Control derives the machine name from the hostname. A duplicate gets a `-1` suffix. Source: `https://tailscale.com/kb/1098/machine-names`.
- MagicDNS gives each device `<machine-name>.<tailnet DNS name>`, for example `monitoring.yak-bebop.ts.net`. Source: `https://tailscale.com/kb/1081/magicdns`.
- Tailnets created on or after 2022-10-20 have MagicDNS on by default. Source: same page.
- On iOS 16 and later, `UIDevice.name` returns a generic name such as "iPhone". The user-assigned name needs an entitlement. Source: `https://developer.apple.com/documentation/uikit/uidevice/name`.
- libtailscale sets `hostinfo.SetApp("libtailscale")` for every node. Source: `LT/tailscale.go` line 104.

### State persistence

- With no `Store`, tsnet writes `Dir/tailscaled.state`. Source: `TS/tsnet/tsnet.go` lines 236-238 and 965-971.
- `FileStore` writes a JSON file with mode `0600`. It does not use the Keychain. Source: `TS/ipn/store/stores.go` lines 158-226.
- An empty `Dir` falls back to `os.UserConfigDir()/tsnet-<program>`. Source: `TS/tsnet/tsnet.go` lines 856-862.
- Each node in one process needs a unique `Dir`. Source: `TS/tsnet/tsnet.go` lines 224-234.
- An in-memory store works only for ephemeral nodes. Source: `TS/tsnet/tsnet.go` lines 849-853.
- The C API sets only `Dir`. It does not expose `Store`. Source: `LT/tailscale.h` lines 65-69.
- A Keychain-backed `ipn.StateStore` needs custom Go glue. **Inference**.
- tsnet uploads logs to `log.tailscale.com` by default. Source: `TS/tsnet/tsnet.go` lines 241-243 and 1100-1137.
- `TS_NO_LOGS_NO_SUPPORT=true` replaces the log transport with a no-op. Source: `TS/logpolicy/logpolicy.go` lines 893-897, `TS/envknob/envknob.go` lines 480-484.

## 3. Second device join

### Can a signed-in node mint a key for the phone?

- No. The LocalAPI route table has no route that creates an auth key. Source: `TS/ipn/localapi/localapi.go` lines 71-97 and feature routes registered with `localapi.Register`.
- Key creation in the Go API client needs an API key or OAuth credential. Source: `TS/client/tailscale/keys.go` lines 75-82, `TS/client/tailscale/tailscale.go` lines 122-126.
- Every API path that makes an auth key needs a credential that an Owner or admin creates first. Sources are in the table below.

### First-party join paths

| Path | How the phone joins | UX cost | Source |
|---|---|---|---|
| Own interactive login | Phone node shows `AuthURL`. User signs in with the same identity provider. | One more sign-in on the phone. Device approval adds an admin step. Key expires after 180 days by default. | `https://tailscale.com/kb/1244/tsnet`, `https://tailscale.com/kb/1028/key-expiry` |
| Login URL opened on another device | Phone node shows `AuthURL` as QR or link. User opens it on a signed-in browser. | The URL must travel from phone to Mac. The Host shows the QR in the Vetro plan, so the direction is reversed. | `https://tailscale.com/docs/install/appletv` |
| Auth key from admin console | User makes a key on the Keys page and gives it to the phone. | Owner, Admin, IT admin, or Network admin role. Key expires in 1 to 90 days. Manual copy. | `https://tailscale.com/kb/1085/auth-keys` |
| API access token | User makes a token. Host calls the API to create a key. | Same roles. Token expires in 1 to 90 days. Token has full API permission. | `https://tailscale.com/kb/1101/api` |
| OAuth client (`auth_keys` scope) | Client-credentials flow creates a tagged key. | User creates the client and a tag. Devices become tag-owned, not user-owned. Token lasts 1 hour. | `https://tailscale.com/kb/1215/oauth-clients` |
| OAuth app (`auth_keys:create:once`) | Authorization-code consent returns an access token that is an auth key. | Owner or Admin creates the app in their own tailnet. Works only for users of that same tailnet. One consent per device. No PKCE or native redirect documented. | `https://tailscale.com/docs/features/oauth-apps/device-provisioning` |
| Workload identity federation | tsnet fields `ClientID`, `IDToken`, `Audience` | Needs an external OIDC identity provider. Not a fit for a consumer phone. | `TS/tsnet/tsnet.go` lines 288-309, `https://tailscale.com/docs/features/workload-identity-federation` |
| Node sharing | Phone stays in its own tailnet. Host node is shared to that user. | Phone needs any Tailscale account. Recipient needs Owner, Admin, or IT admin. A shared machine cannot start connections. | `https://tailscale.com/kb/1084/sharing` |
| Funnel, no phone tailnet | Host exposes a TLS port to the public internet. | Only ports 443, 8443, 10000. TLS only. Non-configurable bandwidth limits. Beta. | `https://tailscale.com/kb/1223/funnel`, `LT/tailscale.h` lines 194-208 |

- The OAuth apps GA post names a third-party integration (Grok Bot). The docs page for device setup says the flow "works only within a single tailnet". I found no source for cross-tailnet use by a public app: **UNCONFIRMED**. Sources: `https://tailscale.com/blog/oauth-apps-ga`, `https://tailscale.com/docs/features/oauth-apps/device-provisioning`.
- The Personal plan allows unlimited user devices and up to 50 tagged resources. Source: `https://tailscale.com/pricing`.

## 4. UDP, throughput, and Network.framework QUIC

### UDP in tsnet

- `Server.ListenPacket` accepts `udp`, `udp4`, and `udp6` and returns a `net.PacketConn`. The IP must be set. Source: `TS/tsnet/tsnet.go` lines 1392-1442.
- `Server.Dial` with `udp` binds a netstack UDP socket. Source: `TS/tsnet/tsnet.go` lines 380-390 and 958.
- `Server.Listen` accepts `udp` and returns per-flow connections. Source: `TS/tsnet/tsnet.go` lines 1305-1323 and 2115-2119.

### UDP in the libtailscale C API

- The C API has no `ListenPacket`. Source: `LT/tailscale.h` lines 25-218.
- `tailscale_dial` hands each `net.Conn` to C through an `AF_LOCAL SOCK_STREAM` socketpair. Source: `LT/tailscale.go` lines 406-467, `LT/fd_other.go` lines 18-22.
- A stream socketpair does not keep datagram boundaries. So UDP through the C API is not safe for QUIC. **Inference** from the source above. I did not test it.

### Network.framework QUIC

- tsnet addresses live in a userspace stack, not on an OS interface. `NWConnection` cannot route to them. **Inference** from `LT/tailscale.h` lines 5-8.
- The SOCKS5 server on the tsnet loopback supports `UDP ASSOCIATE`. Source: `TS/net/socks5/socks5.go` lines 56, 217, 346.
- Apple documents `ProxyConfiguration(socksv5Proxy:)` for iOS 17 and macOS 14. The page does not say if it carries UDP or QUIC. Source: `https://developer.apple.com/documentation/network/proxyconfiguration/init(socksv5proxy:)`. I found no source for QUIC over that proxy: **UNCONFIRMED**.
- A custom Go shim can, in principle, bridge a tsnet `PacketConn` to a loopback UDP socket for `NWProtocolQUIC`. No source tests this design: **UNCONFIRMED**.

### Throughput and latency

| Setup | Result | Source |
|---|---|---|
| macOS to Linux, 66 ms RTT, kernel-mode upload | 180 Mbps | `https://github.com/tailscale/tailscale/issues/20893` |
| Same path, userspace download | 160-245 Mbps | same |
| Same path, userspace upload, v1.102.2 | 22-45 Mbps | same |
| Same path, userspace upload with RACK on | 130-240 Mbps | same |
| Linux netstack TCP before and after GRO, i5-12400 | 4.10 to 9.14 Gbit/s | `https://github.com/tailscale/tailscale/pull/12921` |
| macOS tailcat, M5 Pro Mac minis, 10 GbE, draft branch | 0.92 to 4.6 Gbps | `https://github.com/tailscale/tailscale/pull/21484` (open draft) |
| wireguard-go with kernel TUN and offloads, i5-12400 | 13.0 Gbit/s | `https://tailscale.com/blog/more-throughput` |

- v1.104.5 still disables RACK in netstack. `TS_NETSTACK_ENABLE_RACK` turns it on. Source: `TS/wgengine/netstack/netstack.go` lines 153 and 412-417.
- Netstack GSO and GRO are on for Linux only. Source: `TS/wgengine/netstack/netstack.go` lines 427-433.
- Open issue #21577 reports tsnet TCP stalls under sustained bulk writes. Source: `https://github.com/tailscale/tailscale/issues/21577`.
- Latency of netstack against kernel TUN: **UNCONFIRMED**. No primary source gives a number.

## 5. Coexistence with the official Tailscale app

- The embedded node treats a darwin `utun` with a Tailscale IP as a Tailscale interface and skips it. Source: `TS/net/netmon/state.go` lines 562-607.
- So the embedded node does not use the system tailnet as its underlay. **Inference** from the code above.
- NovaScale says "no VPN permission required". A user review says it runs with the system VPN on. Source: `https://apps.apple.com/us/app/novaaccess-tailnet-terminal/id6749938291`.
- Issue #14892 reported that a tsnet process tried to auto-update a local `tailscaled`. It closed on 2025-02-04. Source: `https://github.com/tailscale/tailscale/issues/14892`.
- With an exit node on in the system app, the embedded node underlay goes through that exit node. **UNCONFIRMED**.
- The Mac machine name and `<hostname>-vetro` are different names. So no `-1` suffix appears. **Inference** from `https://tailscale.com/kb/1098/machine-names`.

## 6. App Store

- NovaScale (formerly NovaAccess), seller GalaxNet Ltd, ships on the App Store. It states "Maintained libtailscale fork" and "no VPN permission required". Source: `https://apps.apple.com/us/app/novaaccess-tailnet-terminal/id6749938291`.
- Tailscale publishes `aperture-plus`, an experimental iOS and macOS browser on TailscaleKit "without running the system VPN". I found no App Store listing for it: **UNCONFIRMED**. Source: `https://github.com/tailscale/aperture-plus/blob/main/README.md` lines 1-5.
- Guideline 5.4 applies to "Apps offering VPN services". They "must utilize the NEVPNManager API" and come from organizations. Source: `https://developer.apple.com/app-store/review/guidelines/`, 5.4.
- An embedded node that carries only app traffic does not use `NEVPNManager`. Apple does not say if App Review calls it a VPN service: **UNCONFIRMED**.
- Guideline 4.2.7 adds LAN-only rules for remote desktop apps that mirror "specific software or services rather than a generic mirror of the host device". Source: same page, 4.2.7.
- Default tsnet log upload to `log.tailscale.com` affects the privacy label. See section 2. **Inference**.

## 7. Cloudflare

### `cloudflared tunnel login`

- The command opens `https://dash.cloudflare.com/argotunnel` with a callback to `https://login.cloudflareaccess.org/`. Source: `CF/cmd/cloudflared/tunnel/login.go` lines 23-25 and 65-104.
- The login transfer passes `shouldEncrypt` as `false`. Source: `CF/cmd/cloudflared/tunnel/login.go` lines 92-104, `CF/token/transfer.go` lines 38-94.
- After login, the user selects a hostname. Source: `https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/create-local-tunnel/`.
- `cert.pem` is one PEM block of type `ARGO TUNNEL TOKEN`. It holds JSON with `zoneID`, `accountID`, `apiToken`, and `endpoint`. Source: `CF/credentials/origin_cert.go` lines 22-27 and 62-80.
- Cloudflare calls `cert.pem` "Account-wide". It "allows users to create, delete, and manage all tunnels for the account". Source: `https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/tunnel-permissions/`.
- The token is valid "until revoked". The certificate is valid for "At least 10 years". Source: same page.

### Tunnel and DNS with only `cert.pem`

- Yes. `cloudflared` builds its API client from the `cert.pem` account ID, zone ID, and token. Source: `CF/credentials/credentials.go` lines 47-62.
- Tunnel create calls `POST /accounts/{account}/cfd_tunnel`. Source: `CF/cfapi/base_client.go` lines 47-52.
- DNS route calls `PUT /zones/{zone}/tunnels/{id}/routes` with the `cert.pem` zone ID. Source: `CF/cfapi/hostname.go` lines 178-192, `CF/cfapi/base_client.go` line 61.
- So DNS routes go to the zone picked at login. **Inference** from the two sources above.

### Access application and policy

- `POST /{accounts_or_zones}/{id}/access/apps` needs "Access: Apps Write", "Zero Trust Write", or "Access: Apps and Policies Write". Source: `https://developers.cloudflare.com/api/resources/zero_trust/subresources/access/subresources/applications/methods/create/`.
- The create request can include inline policies. Source: same page.
- Cloudflare does not publish the permission set of the `cert.pem` token. I found no source for its use with Access APIs: **UNCONFIRMED**.

### OAuth for third-party apps

- Since June 2026, any Cloudflare customer can create OAuth clients for delegated API access. Source: `https://blog.cloudflare.com/oauth-for-all/`.
- Self-managed clients support the Authorization Code flow only. Native and CLI apps use PKCE `S256` with no client secret. Source: `https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/`.
- Scope names match API token permission names. `GET /client/v4/oauth/scopes` is the source of truth. Source: same page.
- A public client needs a domain ownership TXT record. A private client serves only members of its own account. Source: same page.
- Users pick accounts and scopes on consent. They can revoke at any time. Source: `https://developers.cloudflare.com/fundamentals/oauth/authorizing-an-application/`.
- Redirect URI rules for custom schemes or loopback: **UNCONFIRMED**. The page shows only an HTTPS example.
- Tunnel create through the API accepts "Cloudflare Tunnel Write" and `config_src` of `cloudflare` or `local`. Source: `https://developers.cloudflare.com/api/resources/zero_trust/subresources/tunnels/subresources/cloudflared/methods/create/`.

### Quick Tunnels

- A Quick Tunnel gives a random `trycloudflare.com` URL with no account or domain. Source: `https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/trycloudflare/`.
- Limits: no uptime guarantee, 200 in-flight requests, no Server-Sent Events, new hostname each run. Source: same page.
- `--allowed-mail` adds email one-time PIN access. It needs `cloudflared` 2026.9.2 or later and an interactive browser. Source: same page.
- `cloudflared` rejects `--allowed-mail` on named tunnels. Source: `CF/cmd/cloudflared/tunnel/cmd.go` lines 273-278.
- The CLI disclaimer says Quick Tunnels fall under the Online Services Terms of Use. Source: `CF/cmd/cloudflared/tunnel/quick_tunnel.go` line 26.

## 8. Tailscale terms and brand

- The Terms license use "solely for your own personal use or internal business purposes". Source: `https://tailscale.com/terms` §2.1 (updated 2026-08-25).
- The Terms forbid to "commercially exploit any part of the Services" and to "sell, resell, rent or lease use of the Services". Source: same page, §2.3.
- The Terms define Integrations to include tools that "embed certain functionality into a third party platform or service". Source: same page, §1.8.
- The AUP has no clause on embedded clients. Source: `https://tailscale.com/tailscale-aup` (updated 2025-06-30).
- I found no public brand or logo guideline. "Tailscale is a registered trademark of Tailscale Inc." Source: footer of `https://tailscale.com/terms`.
- The Channel Partner Agreement refers to brand guidelines but does not link them. Source: `https://tailscale.com/channel-partner-agreement`.
- No first-party "Sign in with Tailscale" button guideline exists. **UNCONFIRMED** after a search on 2026-12-03.
- The BSD license gives no right to use the Tailscale name for endorsement. Source: `LT/LICENSE` lines 16-18.
- No source says if a free open-source app can show "Sign in with Tailscale" without permission: **UNCONFIRMED**. Ask Tailscale before release.

## UNCONFIRMED items

1. App Store download size of an app with TailscaleKit.
2. Memory use of an embedded node on iOS.
3. Netstack latency against kernel TUN.
4. QUIC through a SOCKSv5 `ProxyConfiguration`.
5. A Go shim that bridges a tsnet `PacketConn` to `NWProtocolQUIC`.
6. Embedded node behavior with a system exit node on.
7. App Review treatment of an embedded node under guideline 5.4.
8. Cross-tailnet use of a Tailscale OAuth app.
9. Cloudflare OAuth redirect rules for native apps.
10. Permission set of the `cert.pem` token.
11. Tailscale permission for "Sign in with Tailscale" wording.
