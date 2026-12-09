# B10/S1 Tailnet Node, Pairing QR v2, and Tailnet Relay Contract

This document gives the facts of the Tailnet Node code, each with its file.
It also maps the criteria of B10/S1 to automated controls.

## Tailnet route

- The tailnet route is `ts://<node>.<tailnet>.ts.net`. It has no port, no path and no query (`TailnetRoute` in `Sources/TransportCore/TailnetRoute.swift`).
- `TailnetRoute.parse` rejects an IP literal, a port and each other scheme.
- The tailnet part is a MagicDNS suffix of 253 bytes or fewer that ends in `ts.net` (`TailnetDomain` in `Sources/TransportCore/TailnetRoute.swift`).
- The Host relay listens on tailnet port 47800 (`TailnetRoute.vetroPort`, and `HostRelayPort` in `Packages/VetroTailnet/go/node/node.go`).
- The Client dials the MagicDNS name of the route on port 47800 (`QuicDialEndpoint.vetroRelay` in `Sources/NetworkAdapters/TailscaleAddressResolver.swift`).
- `TransportRoute.tailnet` holds the route, and its `canonicalString` is the route text (`Sources/TransportCore/EndpointProfile.swift`).

## Pairing QR v2

- The QR is `vetro://pair?v=2` (`PairingPayload` in `Sources/CryptoNoise/PairingPayload.swift`).
- Its keys are `v`, `k`, `p`, `e`, `ep` and `n`, then the optional `nid` and `acct`.
- `nid` is the stable node ID of the Host node. It has 1 to 64 ASCII letters or digits.
- `acct` is the login name of the Tailscale user who signed the Host node in. It has 1 to 254 UTF-8 bytes, with no whitespace, control character or comma.
- The payload rejects each value of `n`, `ep`, `nid` and `acct` that starts with `tskey-`, in uppercase or lowercase.
- A URI of another version fails with `NoiseError.unsupportedPairingVersion` before the decoder checks any other field.
- `PairingPayload.decodeURI` ignores each unknown field.

## Node names

- `TailnetNodeName` accepts 1 to 63 bytes of `a-z`, `0-9` and `-`. The first and the last byte are not `-` (`Sources/TransportCore/TailnetNodeName.swift`).
- `TailnetNodeName.vetroNode(deviceName:)` lowercases the device name. It changes each run of characters that are not ASCII letters or digits to one `-`.
- It cuts the device part, so that the label with its `-vetro` suffix has 63 bytes or fewer.
- A device name with no ASCII letter or digit gives the label `vetro`.
- The node name that the status shows is the first label of the MagicDNS name that Tailscale gives back (`selfFromIPN` in `Packages/VetroTailnet/go/node/status.go`).

## Host relay

- The relay opens one `ListenPacket` on port 47800 for each tailnet address of the Host node (`StartRelay` in `Packages/VetroTailnet/go/node/node.go`).
- Each tailnet peer gets its own loopback UDP socket to the QUIC port on `127.0.0.1` (`Packages/VetroTailnet/go/relay/relay.go`).
- `PeerForLoopbackPort` maps the port of that loopback socket back to the tailnet peer.
- The relay drops each datagram from outside `100.64.0.0/10` and `fd7a:115c:a1e0::/48`.
- `MaxFlows` is 64 flows in total, and `MaxFlowsPerAddr` is 4 flows for each tailnet address (`relayMaxFlows` and `relayMaxFlowsPerAddr` in `node.go`).
- At either limit, a new peer replaces the least recently used flow of its own tailnet address (`leastRecentlyUsedFlowLocked` in `relay.go`).
- So a Client can dial one Host again and again, and one address never holds more than 4 of the 64 flows.
- The relay drops the datagram of a new peer at a limit when its address holds no flow.
- A flow closes after 60 s with no datagram in either direction, and the relay forgets its loopback port (`relayIdleTimeout` in `node.go`).
- The QUIC listener of the relay binds `127.0.0.1` only (`HostQuicIngress.tailnetRelay` in `Sources/NetworkAdapters/HostTailnet.swift`).
- `classifyRelayFlow` accepts a connection only from an IPv4 loopback port that maps to a relay flow with a tailnet address.
- `HostQuicServer` rejects each other relay connection before Noise (`Sources/NetworkAdapters/HostQuicServer.swift`).

## Peer gate before Noise

- Each tailnet flow runs whois on the real tailnet address of the peer before Noise (`authorizeTailscalePeer` in `Sources/NetworkAdapters/HostSessionArbiter+Tailscale.swift`).
- Then the saved signer policy runs, also before Noise (`TailnetSignerPolicy` in `Sources/TransportCore/AccessPolicy.swift`).
- The signer policy admits an untagged node of the user who signed the Host node in.
- A tagged node or a node of another user passes only through the opt-in policy of the owner.
- While the node runs, `HostTailnet` sets the whois source and the signer from the node status (`Sources/NetworkAdapters/HostTailnet.swift`).
- Each change of the whois source or the signer ends each tailnet Session (`setTailnetPeerVerifier`).
- After whois passes for a tailnet Session, the Host saves the stable node ID of the Client with its Pairing (`PairedPeer.tailnetNodeID` in `Sources/NetworkAdapters/PeerStore.swift`).
- A Pairing that the Host saved before this change loads with no node ID.

## Node state and logs

- The node keeps its state in the file `vetro-node.state` in its state directory (`Packages/VetroTailnet/go/node/statestore.go`).
- AES-256-GCM seals that file. Each write uses a new random nonce, authenticates the `VTS1` header, and sets the file mode to `0600`.
- The 32-byte key comes from `TailnetNodeConfiguration.stateKey` (`Sources/NetworkAdapters/TailnetNodeDriver.swift`).
- ADR 0008 D4 keeps that key in the Keychain. The app code that makes the key and starts a node is added by the Remote Setup and join flow changes.
- Before each start, the node turns on `TS_NO_LOGS_NO_SUPPORT` (`prepareNodeEnvironment` in `Packages/VetroTailnet/go/node/node.go`).
- Before each start, the node also unsets `TS_AUTHKEY`, `TS_AUTH_KEY`, `TS_CLIENT_SECRET`, `TS_CLIENT_ID`, `TS_ID_TOKEN` and `TS_AUDIENCE`.
- The node sets `Logf` and `UserLogf` of its `tsnet.Server` to `logger.Discard` (`New` in `Packages/VetroTailnet/go/node/node.go`).
- The file `Packages/VetroTailnet/go/build-tags` holds the Go build tags of the node: `ts_omit_logtail`, `ts_omit_cachenetmap`, `ts_omit_favorites`, `ts_omit_serviceclientprefs`, and `ts_omit_webclient`. The xcframework build, the Go tests and CI read the tags from that file.
- `ts_omit_logtail` removes the logtail feature, so `tsnet` writes no log buffer (`tailscaled.log1.txt`, `tailscaled.log2.txt`) and no `tailscaled.log.conf` (`startLogger` in `tailscale.com/tsnet` v1.106.3).
- `ts_omit_cachenetmap` removes the netmap disk cache. With that feature, a grant of `NodeAttrCacheNetworkMaps` makes `tsnet` write the netmap as plain JSON under `profile-data/<id>/netmap-cache/`.
- That netmap holds the node name, the peer names, the tailnet addresses and the login names (`writeNetmapToDiskLockedWithPeers` in `tailscale.com/ipn/ipnlocal` v1.106.3).
- It also holds the tailnet domain, the public machine key and the packet filter (`netmapcache` in `tailscale.com/ipn/ipnlocal` v1.106.3).
- `ts_omit_favorites` and `ts_omit_serviceclientprefs` remove two features that write a file store under `profile-data/<id>/`. `tsnet` v1.106.3 does not link them. The tags also remove them from a later version that links them.
- A node start fails with `ErrPlaintextFeatureLinked` when the build keeps one of these four features. The error names the missing tag (`prepareNodeEnvironment` in `Packages/VetroTailnet/go/node/node.go`).
- The build keeps Tailnet Lock, so on a locked tailnet the node examines the key signature of each peer.
- On a locked tailnet, `tsnet` writes the Tailnet Lock state in plaintext under `tka-profiles/<profile id>/` in the state directory (`chonkPathLocked` and `tkaBootstrapFromGenesisLocked` in `tailscale.com/ipn/ipnlocal` v1.106.3).
- Those files hold only public Tailnet Lock data. The AUMs hold the public lock keys, the disablement values and the state IDs. One file holds the hash of the last active AUM.
- After the netmap with a peer arrives, the state directory holds only `vetro-node.state` and the Tailnet Lock files. The same is true after the node stops.
- `TestNodeStateDirectoryHoldsOnlyTheSealedStateFileAndPublicTailnetLockData` in `Packages/VetroTailnet/go/node/logservice_test.go` shows this.
- In that test, the test control grants `NodeAttrCacheNetworkMaps` and Tailnet Lock. A second node joins and locks the tailnet with its own lock key.
- No file in the state directory holds a node name or a tailnet address in plaintext. The test also fails when no Tailnet Lock file appears.
- In that test, a stock node is the positive control. Its netmap cache holds the name of the peer.
- The test builds the node as a plain binary with the tags in `build-tags`, because `tsnet` writes no log buffer in a `go test` binary.
- `ts_omit_logtail` also removes the log upload, so the node sends no request to the log service (`TestNodeSendsNoRequestToTheLogService` in `Packages/VetroTailnet/go/node/logservice_test.go`).
- `TS_NO_LOGS_NO_SUPPORT` sets `NoLogsNoSupport` in the Hostinfo that the node sends to the control plane. So the control plane knows that the node sends no logs.
- `TestNodeTellsTheControlPlaneItSendsNoLogs` in `logservice_test.go` reads that flag in the test control. It fails when the node start does not set the knob.
- In that test, a stock node is the positive control, and its Hostinfo does not set the flag.
- The runtime reads the node status each 2 s. After a failed read, it doubles the delay, up to 60 s (`Sources/NetworkAdapters/TailnetNodeRuntime.swift`).

## Peer paths

- `classifyPeerPath` gives Offline for a peer that is not online (`Sources/TransportCore/TailnetPeerPath.swift`).
- For an online peer, it gives Direct for a current address and Peer relay for a peer relay address.
- With neither address, it gives Relay for `Active` traffic, and Idle for no traffic.
- The peer `Relay` field does not decide the path, because each peer has a home relay region.
- A ping by stable node ID sends one disco ping with a 5 s timeout (`Ping` in `Packages/VetroTailnet/go/node/node.go`).
- The next status read gives the result of that ping as `lastPing`.

## Client packet path

- `OpenPacketPath` finds the address of the peer by its stable node ID in a new status read (`Packages/VetroTailnet/go/node/node.go`).
- It dials that address on port 47800 and returns a loopback UDP port on `127.0.0.1` (`Packages/VetroTailnet/go/node/packetpath.go`).
- The first loopback sender locks the path. The path drops each datagram from another sender and sends each reply to the first sender only.
- `ClosePacketPath` closes the loopback socket and the tailnet socket of one path. A port with no path is a no-op (`Packages/VetroTailnet/go/node/node.go`).
- `TailnetNodeDriver.closePacketPath(port:)` calls it through `VetroTailnetClosePacketPath`. A node stop closes each path.
- One Client can open, use and close 16 paths in a row to one Host, and each path gets its reply (`TestSixteenClientPacketPathsInARowToOneHostEachGetTheirReply` in `live_test.go`).
- Each pairing, connect, failover cycle, Connection Check and route test of the Client opens its paths in one `TailnetDialScope` (`Sources/NetworkAdapters/ClientTailnet.swift`).
- At the end of the operation, the scope closes each path that no transport took.
- A connect or failover transport takes the path that it dials. It closes that path when its dial fails, at its next dial, or when it closes (`TailnetPathTransportSession` in `apps/ClientApple/Pairing/ClientTransportSession.swift`).
- Each path takes only its first sender. So a failover cycle probes a tailnet candidate on one path and dials it on a new path.
- `dialTargetForNewSender` opens that new path (`apps/ClientApple/State/ClientRouteDialer+FailoverDial.swift`). The scope end closes the path of the probe.
- With a fake path that takes only its first sender, a failover connects over the tailnet (`failoverConnectsOverTheTailnetWhenEachPacketPathTakesOnlyItsFirstSender` in `apps/ClientAppleTests/ClientFailoverTests.swift`).

## Client node

- `clientNodeCommand` gives `run` in the foreground when the Remote access switch is on, on each tier (`Sources/TransportCore/TailnetNodeState.swift`). ADR 0010 D1 changed this rule. Before it, only the Personal tier ran the node.
- It gives `stop` in the background on each tier, and when the switch is off.
- On Free, `routeAccess` allows the tailnet route of the included Host only (`Sources/TransportCore/RouteAccess.swift`).
- `stop` closes each node socket and keeps the sign-in. `logout` removes the sign-in (`TailnetNodeDriver` in `Sources/NetworkAdapters/TailnetNodeDriver.swift`).
- The Remote access switch also gives `stop` when it is off (`ClientTailnet.apply` in `Sources/NetworkAdapters/ClientTailnet.swift`).
- With `run`, the node starts at launch or at foreground return only when the device has a stored sign-in (`hasStoredSignIn` in `apps/ClientApple/State/ClientTailnetSettings.swift`).
- With no stored sign-in, the node starts only when the user starts the join flow. So the device contacts Tailscale only after the user asks.
- The Host follows the same rule at hosting start (`hasStoredSignIn` in `apps/HostMac/State/HostTailnetSettings.swift`). Its node starts on Sign in to your tailnet.
- Each app sets the stored sign-in when its node runs. The Client clears it before Use another account signs the node out (`useAnotherTailnetAccount` in `apps/ClientApple/State/WorkspaceStore+Tailnet.swift`).

## Remote Setup and Client join

- `remoteSetupStep` maps each node state to one Remote Setup action and one plain line (`apps/HostMac/State/HostRemoteSetupState.swift`). The Remote Access pane of the Settings window shows it (`RemoteAccessPane` in `apps/HostMac/UI/Settings/RemoteAccessPane.swift`).
- `reachHost` maps the tier, the switch, the node state, the signer account, the Session and the peer status to one reach case (`Sources/TransportCore/TailnetReach.swift`).
- The join card, the Host row word, the Tailscale page and the Connection Check reach card read that reach case (`apps/ClientApple/UI/TailnetJoinCardView.swift` and `apps/ClientApple/UI/TailnetPageView.swift`).

## Acceptance criteria

- The QR of the Host advertises `ts://<node>.<tailnet>.ts.net` with no port and with the `nid` field. The Client pairs and reconnects on that route [criterion:TN-ROUTE-1].
- The encoded QR keys are equal to the v2 allowlist, and no field value starts with `tskey-` [criterion:TN-QR-1].
- When whois denies a tailnet peer, its dial fails before Noise with 0 saved Pairings. A dial from the LAN does no whois [criterion:TN-WHOIS-1].
- A Client in the background and a Client with the Remote access switch off run no node, on each tier. A device with no stored sign-in starts its node only after the user asks [criterion:TN-CLIENT-1].
