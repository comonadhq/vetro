# B10/S2 Remote Setup Approval, Expiry, Rename and Sign-Out Contract

This document gives the facts of the B10/S2 code, each with its file.
It maps the criteria of B10/S2 to automated controls.
It also holds the device walk script of B10/S2 step 12.
The B10/S1 contract in `docs/reference/b10-s1-tailnet-node-contract.md` gives the facts of the Tailnet Node, the relay and Pairing QR v2.

## Client sign-in request

- `CoreProtocol` uses protocol version 3 (`ControlMessage.currentProtocolVersion` in `Sources/CoreProtocol/ControlMessage.swift`). ADR 0009 D1 records this decision.
- Tag 17 is `ControlMessage.clientSignInRequest(url:)`. It carries one URL of `ControlMessage.maxSignInURLBytes` bytes or fewer, which is 2048 bytes.
- The codec writes and reads that URL with the 2048-byte limit (`Sources/CoreProtocol/ControlMessage+Codec.swift`).
- `SessionStateMachine` accepts tag 17 only from the Client and only after the hello exchange (`hasExchangedHello` in `Sources/CoreProtocol/SessionStateMachine.swift`).
- A hello of version 2 fails with `ProtocolError.unsupportedProtocolVersion`. The peer shows the update line, as a version 1 hello does at version 2.

## Approval URL check

- `checkSignInApprovalURL` passes only `https://login.tailscale.com/a/<code>` (`Sources/TransportCore/TailnetApprovalURL.swift`).
- The text has 2048 bytes or fewer. It has no user info, no port, no query and no fragment.
- `<code>` has 1 or more bytes. Each byte is an ASCII letter, an ASCII digit, `-` or `_`.
- The text must be equal to `https://login.tailscale.com` and the path, with no other text. A backslash path or an empty port fails as `malformed`.
- Each failure gives one case of `TailnetApprovalURLRejection`: `tooLong`, `malformed`, `notHTTPS`, `hasUserInfo`, `hasPort`, `wrongHost`, `hasQuery`, `hasFragment`, `wrongPath`, `emptyCode` or `invalidCode`.
- A lookalike host with a Cyrillic letter fails as `wrongHost`. A `next_url` query fails as `hasQuery`. The path `/admin/settings/keys` fails as `wrongPath`.
- `checkSignInApprovalURL` is a pure function with no I/O. The fuzz target `SignInRequestFuzz` sends random tag 17 frames through the codec (`Sources/VetroFuzz/SignInRequestFuzz.swift`).

## Node loss

- A node state ends each tailnet Session when it is `stopped`, `signedOut`, `awaitingLogin`, `awaitingApproval` or `failed` (`endsTailnetSessions` in `Sources/NetworkAdapters/TailnetNodeRuntime.swift`).
- The states `starting` and `running` keep each tailnet Session.
- The library gives `awaitingApproval` only when the network map says that an admin did not approve the node. A slow start does not give it.
- The runtime reads the node status each 2 s. One failed read keeps the last state.
- The second failed read in a row publishes the failure (`failedReadsInARowThatLoseTheNode` in `TailnetNodeRuntime.swift`). A successful read sets the count to 0 again.
- `signedOut` and `awaitingLogin` carry a `TailnetSignedOutReason` (`Sources/TransportCore/TailnetNodeState.swift`).
- The reason is `keyExpired` when the key expiry of the self node is at or before the current time. Otherwise the reason is `notSignedIn` (`tailnetNodeState` in `TailnetNodeRuntime.swift`).
- On the Host, a state that ends tailnet Sessions closes the relays and clears the tailnet peer verifier of the arbiter (`HostTailnet.follow` in `Sources/NetworkAdapters/HostTailnet.swift`). That ends each tailnet Session.
- On the Client, the same state starts failover in that update when the active route is a tailnet route (`receiveTailnetState` in `apps/ClientApple/State/WorkspaceStore+Tailnet.swift`).
- The failover tears down the Session and dials the next saved route (`failOverFromTailnetNodeLoss` in `apps/ClientApple/State/WorkspaceStore+Failover.swift`). With no other route, the failover ends as exhausted.
- Node loss removes no Pairing on the Host or on the Client.
- The Host shows the `keyExpired` reason when it holds a stored sign-in (`expiredWhenSignInIsStored` in `apps/HostMac/State/HostRemoteSetupState.swift`).
- The Client shows `signedOut(.keyExpired)` for a sign-in URL that the user did not ask for (`ClientTailnet.presented` in `Sources/NetworkAdapters/ClientTailnet.swift`).

## Peer check at each status read

- While the node runs, each status read makes the Host run whois again for the peer of each tailnet Session (`recheckTailnetPeers` in `Sources/NetworkAdapters/HostSessionArbiter+Tailscale.swift`).
- A new tag, another user, an expired key or a device that is not in the tailnet can fail the policy. That peer loses its Session at once, also when it is offline (`TailnetSignerPolicy.authorize` in `Sources/TransportCore/AccessPolicy.swift`).
- The online flag tells only if the peer has a connection to the coordination server. A phone that changes its network can lose that connection for a moment, and its Session still works.
- So an offline peer that the policy allows, or a failed whois, ends the Session only after 15 checks in a row (`unprovenTailnetChecksThatEndASession`). That is about 30 s. When each lookup reaches its limit of 3 s, the Host skips each second status read, and the time is about 60 s. One good check sets the count to 0.
- The check runs in its own task (`checkPeers` in `Sources/NetworkAdapters/HostTailnet.swift`). So a node loss and a Sign Out end the Session also while a lookup waits.
- A change of the Host policy is stricter. An offline peer or a failed whois then ends the Session at once.
- A whois reply with no online flag means that the server does not tell it. The Host then uses the peer as online.
- A dial from an offline peer fails before Noise, as before.

## Sign Out

- Host Sign Out first ends each tailnet Session. It closes the relays, clears the peer verifier and waits for each node ID write to end (`HostTailnet.signOut` in `Sources/NetworkAdapters/HostTailnet.swift`).
- Then the node logs out, stops, replaces the state key and removes each file in its state directory (`TailnetNodeRuntime.signOut`).
- Then the Host clears the node ID of each Pairing (`clearTailnetNodeIDs` in `Sources/NetworkAdapters/PeerStore.swift` and `apps/HostMac/Security/KeychainPeerStore.swift`). Each Pairing keeps its key.
- Each step runs when an earlier step fails. The first failure is the result: `logoutFailed`, `stateFilesRemain` or `nodeIDsRemain` (`TailnetSignOutError`).
- A failed logout means that the admin console still lists the device. Remote Setup then tells the owner to remove it there.
- The Host clears its stored sign-in and stops the relay QUIC server (`confirmTailnetSignOut` in `apps/HostMac/State/HostSessionController+RemoteSetup.swift`).
- Before Host Sign Out, the confirmation names the count of paired Clients with a node ID (`TailnetSignOutConfirmation` in `HostRemoteSetupState.swift`).
- Client Sign Out logs the node out, stops it with each packet path and removes its state files (`ClientTailnet.signOut`).
- Before Client Sign Out or Use another account, the confirmation names each paired Host with a tailnet route (`TailnetAccountChangeConfirmation` in `apps/ClientApple/State/TailnetPage.swift`).
- That list comes from the saved Pairings, so a stopped node gives the same list (`tailnetAccountChangeConfirmation` in `apps/ClientApple/State/WorkspaceStore+TailnetAccount.swift`).
- Sign Out keeps each Pairing and each LAN route. After Sign Out, the next sign-in makes a new node with a new stable node ID.
- Sign Out and a state reset replace the state key in the Keychain (`replaceKey` in `HostTailnetStateKeyStore.swift` and `ClientTailnetStateKeyStore.swift`). A backup or a disk snapshot of the old state file then stays closed.
- When the Keychain keeps the old key, the state files still go, and the result is `stateFilesRemain`. The user then signs out again. That second Sign Out makes no logout and replaces the key.
- The app keeps this open step only in memory. After a new launch, the old key stays until the next Sign Out.
- A Stop Hosting while the node closes does not stop the change of the key. A new sign-in waits for the end of the Sign Out, so it uses the new key (`untilNodeChangeEnds` in `HostTailnet.swift`).
- Use another account keeps the state key, because the node writes its state file again.
- The state folder of the Host has mode `0700` and stays out of backups (`HostTailnetStateKeyStore.stateDirectory`). The Host sets both at each launch, also for a folder from an earlier version.
- A backup from before this change can hold the old state file. The next Sign Out closes it.

## Rename

- The Host saves the new node name in its app settings (`nodeName` in `apps/HostMac/State/HostTailnetSettings.swift`).
- Then a node that serves stops and starts again on its state with the new name (`HostTailnet.rename`). The stable node ID, the QR route and each Pairing stay.
- Each tailnet Session ends during that restart. The Client then reaches the Host by its stable node ID.
- At the next launch, the saved Host name wins over the device name (`HostAppBootstrap.makeHostTailnet` in `apps/HostMac/VetroHostApp.swift`).
- A new Host name must be a valid `TailnetNodeName` that ends in `-vetro` (`parseTailnetNodeNameDraft` in `HostRemoteSetupState.swift`).
- Tailscale can give back a name unlike the saved name. Remote Setup then shows one line on the admin console setting (`tailnetNodeNameLine` in `HostRemoteSetupState.swift`).
- That line is "The admin console keeps the name `<returned>`. Turn on "Auto-generate from OS hostname" there to use `<saved>`."
- The Client saves the device name and the node name, then restarts a started node with the new name (`renameTailnetDevice` in `WorkspaceStore+TailnetAccount.swift`). A stopped node stays stopped (`ClientTailnet.rename`).
- The Client device name footer names the admin console setting only for a returned name unlike the saved name (`apps/ClientApple/UI/TailnetPageView.swift`).

## Renew

- Remote Setup shows Renew Sign-In for `signedOut(.keyExpired)` and for `awaitingLogin` with the `keyExpired` reason (`remoteSetupStep` in `HostRemoteSetupState.swift`).
- Renew signs in again on the same state. It makes 0 logout calls and 0 reset calls, so the stable node ID stays.
- The Client page shows Renew Sign-In for an expired key. Renew runs the sign-in of `ClientTailnet` on the same state (`renewTailnetSignIn` in `WorkspaceStore+TailnetAccount.swift`).
- A hint shows from 14 days before the key expiry (`TailnetExpiryHint` in `HostRemoteSetupState.swift` and `TailnetPage.swift`). The hint gives the count of days before the expiry, with a minimum of 1.

## Remote Setup status and peer pings

- While the Remote Setup window is open, its rows follow each status read of the runtime (`watchRemoteSetup` in `HostSessionController+RemoteSetup.swift`).
- While the window is open, the Host pings each paired Client by its stable node ID each 30 s (`remoteSetupPingInterval`).
- A closed window stops the pings and the status follow.
- Open Admin Console opens `https://login.tailscale.com/admin/machines?q=<node name>` (`tailnetDeviceAdminURL`). The host of that URL is the host of `tailnetAdminConsoleURL`.

## Relay flow close and node quota

- When the arbiter rejects a relay connection before Noise, the QUIC server sends the rejection reply. Then it closes the relay flow of that peer (`authenticateOrRejectIncoming` in `Sources/NetworkAdapters/HostQuicServer.swift`).
- `closeRejectedFlow` calls `TailnetNodeDriver.closeFlow` with the loopback port and the peer of the flow (`HostTailnet.swift`).
- The relay closes that flow 2 s after the call, so the rejection reply still reaches the peer (`relayDeniedCloseDelay` in `Packages/VetroTailnet/go/node/node.go`).
- Traffic does not delay that close. Each other flow stays open, also a flow of another peer on the same loopback port (`CloseFlow` in `Packages/VetroTailnet/go/relay/relay.go`).
- The relay finds the node of a new peer address with whois, with a 2 s timeout (`peerNodeOf` in `node.go`). The relay drops a datagram from an address that no node owns.
- One peer node holds at most 4 flows over all of its addresses (`relayMaxFlowsPerNode`). The relay holds at most 64 flows.
- At a limit, a new peer replaces the least recently used flow of its own node. With no such flow, the relay drops the new peer.
- The C call is `VetroTailnetCloseFlow` (`Packages/VetroTailnet/go/capi/capi.go` and `Packages/VetroTailnet/headers/VetroTailnetGo.h`).

## Device walk script

The owner runs this walk in B10/S2 step 12 on a physical Mac and a physical iPhone.
Each line tells you what to do and what you must see.
Record the screen of both devices for the whole walk.

Before the walk, make sure of these conditions:

- The iPhone has no Tailscale app.
- The Mac runs the Host build of the B10/S2 branch, and the iPhone runs the Client build of that branch.
- The Client has a plan.
- The Mac has no saved Vetro state, so the next Host launch is a first launch.
- The tailnet has device approval off for runs 1 to 5.

### Run 1. First launch to a cellular Session

This run used the B10/S2 build. `docs/reference/b20-s3-first-run-contract.md` holds the present first run.

| # | Do | See |
|---|---|---|
| 1 | Start a timer. Open Vetro for Mac for the first time. | The Remote Setup window opens. It offers Tailscale with "Private, no domain needed". Cloudflare Tunnel shows "Uses your own domain". |
| 2 | Select Tailscale. Click "Sign In to Tailscale". | The Tailscale sign-in page opens in the default browser. The window shows "Finish sign-in in your browser" and a Cancel button. |
| 3 | Sign in to your tailnet in the browser. | The window shows "Signed in as `<your account>`", the tailnet name, the node name `<mac-name>-vetro` and the QR. A 120 s ring renews the QR. |
| 4 | On the iPhone, with Wi-Fi on the Mac network, open Vetro. Tap Add Host, then Scan. Scan the QR. | The Mac shows in the lobby. The card of the Mac shows "Works on the same Wi-Fi". |
| 5 | Tap "Use It Anywhere", then "Connect This iPhone". On the Mac, click Open Sign-In Page. | The sheet says that the Mac now works from anywhere. The Host row shows Ready, and the reach line shows "Ready on Wi-Fi and cellular". |
| 6 | Look at the Mac. | Remote Setup shows "`<iPhone model>` joined as `<iphone-name>-vetro`". The menu bar summary shows the same peer. |
| 7 | On the iPhone, turn off Wi-Fi. Open the Mac in the lobby. | A Session starts over cellular. The Host row shows Connected, and the reach line shows "Connected over the tailnet". |
| 8 | Stop the timer. | The time from step 1 to the Session of step 7 is 120 s or less. Write the time in the walk log. |

### Run 2. Lock and return

| # | Do | See |
|---|---|---|
| 1 | Close the Session. Lock the iPhone for 60 s. Keep Wi-Fi off. | Nothing shows on the Mac for the iPhone. |
| 2 | Unlock the iPhone and open Vetro. Start a timer. | The Host row shows Ready within 3 s. Write the time in the walk log. |

### Run 3. Rename and Renew

| # | Do | See |
|---|---|---|
| 1 | On the Mac, in Remote Setup, type a new device name that ends in `-vetro`. Click Rename. | Remote Setup shows the new node name. If the admin console keeps the old name, the line on "Auto-generate from OS hostname" shows. |
| 2 | On the iPhone, open the Mac in the lobby. | A Session starts over cellular with no new scan. The Paired Macs list on the Tailscale page shows the new node name. |
| 3 | Quit Vetro for Mac and open it again. | Remote Setup shows the new node name again. |
| 4 | Make the node key of the Mac expire. One method is the device key expiry call of the Tailscale API. | Remote Setup shows "Sign-in expired" and Renew Sign-In. Each paired device stays in the Paired Devices list. |
| 5 | Click Renew Sign-In and sign in in the browser. | Remote Setup shows "Signed in as `<your account>`" with the same node name. The iPhone reaches the Mac with no new scan. |

### Run 4. System Tailscale VPN on

| # | Do | See |
|---|---|---|
| 1 | Install the Tailscale app on the iPhone. Sign in and turn on its VPN. | The Tailscale app shows its VPN as connected. |
| 2 | Keep Wi-Fi off. Open Vetro and open the Mac in the lobby. | A Session starts over cellular. Write in the walk log if the dial fails. |
| 3 | Turn off the VPN and delete the Tailscale app. | Vetro still shows Ready for the Mac. |

If step 2 of run 4 fails, premise P3 of the B10 plan is false.

### Run 5. Sign Out

| # | Do | See |
|---|---|---|
| 1 | On the iPhone, open the Tailscale page. Tap Sign Out. | The confirmation names each paired Mac with a tailnet route. It says that each Mac stays paired. |
| 2 | Confirm Sign Out. | The page shows that the device is not signed in. The Mac stays in the lobby. On the Mac Wi-Fi, a LAN Session starts. |
| 3 | On the Mac, click Sign Out in Remote Setup. | The confirmation names the count of paired devices that lose remote access. |
| 4 | Confirm Sign Out. | Remote Setup shows "Not signed in". Each paired device stays in the list. A LAN Session from the iPhone still starts. |

### Run 6. Device approval

| # | Do | See |
|---|---|---|
| 1 | In the admin console, turn on device approval for the tailnet. | The setting shows as on. |
| 2 | On the Mac, click "Sign In to Tailscale" and sign in in the browser. | Remote Setup shows "Waiting for approval" and Open Admin Console. |
| 3 | Click Open Admin Console. | The browser opens the Machines page with the filter `q=<node name>`. The list shows only the node of this Mac. |
| 4 | Approve the node. | Remote Setup shows "Signed in as `<your account>`" and the QR. |

After run 6, set device approval back to its value before the walk.

## Acceptance criteria

- The approval URL check passes only `https://login.tailscale.com/a/<code>` with no query or fragment. `http`, a longer host, user info, a port, a lookalike host, `/admin/settings/keys`, a `next_url` query and a fragment fail [criterion:APPROVE-PATH-1].
- An owner click opens only the request that its prompt shows. A tailnet request, a URL that fails the check and no click each open 0 pages. A second request before the click closes the old prompt with 0 pages [criterion:APPROVE-BIND-1].
- Signed out, awaiting sign-in, stopped, or two failed status reads in a row end the tailnet Session on the Host and the Client. One failed read keeps it, and each Pairing stays [criterion:NODELOSS-1].
- A node that waits for approval ends each tailnet Session. A peer that the policy denies loses its Session at the next status read. An unproven peer loses it after 15 checks in a row [criterion:NODELOSS-2].
- The state folder of the Host is private and stays out of backups. After a Sign Out or a state reset, no saved key opens an old state file [criterion:STATE-KEY-1].
- A returned node name unlike the saved name shows one line on the admin console setting. A saved Host name wins at the next launch [criterion:RENAME-2].
