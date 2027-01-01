# New addresses of a Mac

This contract gives the facts of issue #285.
A phone learns the addresses of its Mac from the pairing code.
With this function it also learns each new address inside a Session, with no second scan.

## What the Mac sends

- After the welcome, the Mac sends one list to the phone of the Session (`HostSessionController.followNewAddresses`). It sends a new list only after a change.
- The Mac compares its list each 5 seconds while a phone with this function is connected. With no Session it does nothing. One comparison reads the network interfaces and makes no network call.
- The list has the addresses of the pairing code: one address in the local network, Tailscale and one tunnel (`buildPairingRoutes`). It also has the node ID and the account of Tailscale, as the code does.
- The list holds no token, no password and no key.
- `pausedKinds` names each kind that still belongs to the Mac and has no address at this moment. Examples are a tunnel that is off, a sign-in with no connection to Tailscale and a Mac with no local network.
- A temporary tunnel has no pause. Its name never comes back.
- The list holds only a private address of the local network (10/8, 172.16/12, 192.168/16, and fc00::/7 for IPv6). A network can give a Mac a public address of its choice. The phone would then call this address from everywhere. With such an address, the local network has a pause.
- The address of a real network interface comes before the address of a virtual one, also in the pairing code.
- With no usable IPv4 address on Wi-Fi or Ethernet, the Mac takes an IPv6 address there (`HostNetworkAddressResolver.selectPreferredAddress`). A private one comes first, and a permanent one comes before a temporary one. A link-local address or an old one is no such address. The IPv4 address of a virtual network comes last. An IPv4 address that macOS makes only for the translation on an IPv6 network (192.0.0.0/29) does not count.
- A named tunnel belongs to the Mac from its first start until the owner signs out (`HostCloudflareState.ownsNamedTunnel`). Sign Out is there for a tunnel of a browser sign-in and for a tunnel with a typed token. The text fields of the form do not count. When the Mac cannot read its saved tunnel, the tunnel also has a pause. After a hidden Keychain comes back, the Mac reads the tunnel again.

## What the phone does

- The rule is one pure function (`SavedHostAddresses.updated`). It adds each listed address.
- It removes a Tailscale address or a tunnel only when the list does not have it and its kind has no pause. So a sign-out, a new name and another tunnel remove an address.
- An address of the local network belongs to one network. Only a Session in the local network changes such addresses, and only with a list that has one. The address of the Session comes first, then the new one. At most two others stay. The address of the Session and a typed address each take one of these two places. So the phone knows the Mac at home and in the office. A new port replaces the old one.
- An old local address costs almost no time. `docs/reference/first-answer-contract.md` has the order and the reason that the phone shows.
- A wake asks all local addresses at the same time.
- It keeps the address of the present Session. An empty result changes nothing.
- It never removes the address that a person typed at the pairing (`PairedHostRecord.typedEndpoint`). The Mac does not know such an address and cannot list it. Only a typed temporary tunnel goes away with its tunnel.
- A Session over a Mac that the phone found in the local network has the found name as its address. So it protects no old address.
- One wrong address refuses the whole list, as in a pairing code. The Session goes on. The phone uses the same parser (`TransportRoute.parse`), and each address needs its scheme.
- A Tailscale address keeps the node ID that belongs to it. A new name with no node ID gets no old one.
- Two saved Macs can have the same Tailscale name with different node IDs. The phone then uses no saved node ID and asks Tailscale for the name. Tailscale gives the Mac that has this name now, and the phone asks this Mac for its key.
- When a named tunnel goes away, the phone also deletes its saved sign-in for that name. It keeps the sign-in when another Mac uses the same name.
- When a Mac gets its first Tailscale address in a Session on the local network, the Session shows one message with one button. It starts the sign-in of this device, and the Mac asks for one click (`WorkspaceStore.macToFinishInSession`).
- The phone writes only a changed record. A tap on a way in Mac Details shows each address and the day when the phone added it. An address of an earlier version has no day, and the page then shows none.

## Who can use this

- The list comes only inside the encrypted Session, from the Mac whose key the phone saved. The phone uses the list only for this Mac and only during this Session.
- A device on the way can end the Session. It cannot read, change or make a list. A new address also proves nothing: the phone still asks for the key of the Mac on each address.
- A device that blocks Tailscale or a tunnel for the Mac removes nothing, because the kind then has a pause.
- A device that takes the local network away from the Mac also removes nothing.
- A person with control of the Mac can send wrong addresses. The phone then calls them, as it does for a wrong pairing code.

## Earlier apps

- Tag 96 (`hostAddresses`) needs bit 24 (`newAddresses`) on both sides. With an earlier app on one side, nothing changes.
- An earlier phone app ignores the dates in a saved record and drops them at its next write.

## Limits

- A phone that typed its address with an earlier version has no mark for it. The address can then go away after some Sessions in the local network, and the person types it again.
- A Mac in a network with only public addresses teaches no local address. Its pairing code still has it.
- The limit of two others counts addresses, not networks. A network that gives the Mac a new address three times in local Sessions replaces the older ones. Tailscale and the tunnel stay, and the next local Session teaches the address again.
- A network can use the address range of Tailscale. The Mac does not name such an address, and it can then name the address of a virtual network.
- A phone that has only Sessions over Tailscale or a tunnel learns no local address.
- When two saved Macs have one Tailscale name, the phone reaches only the Mac that has this name now. The other Mac needs one Session over another address, and the phone then learns its new name.
- After a temporary tunnel ends, the phone keeps no address for it. It learns the next one in the next Session.
- When the owner changes the name of a tunnel that is off, the phone keeps the old name until the new tunnel runs.
- The phone learns nothing without a Session. A person who is away and has no working address must first come back to the network of the Mac. On cellular, the card of the Mac says so and offers a reminder. On another Wi-Fi, the page behind Use It Anywhere offers it (`docs/reference/b20-s10-first-screen-macs-contract.md`).
- A temporary IPv6 address of a Mac can change after a day. The pairing code has the present one, and a Session teaches only a private one.
- Nobody tried a phone and a Mac on a real network with only IPv6 (NAT64) yet. Internet Sharing on a Mac can make one.
- Nobody walked this with a real tunnel yet. A person pairs at home, starts a tunnel, opens one Session at home and then connects over cellular data.

## Formal model

- `formal/NewAddresses.tla` has a Mac in one of two networks, with a kind that is on, paused or gone. A list can get lost or be wrong, and a Session uses one address. The model has no more than two local networks, so it does not reach the limit of two others. The tests hold this limit.

## Acceptance criteria

- Given a phone in a Session, when the Mac gets a new address, then the Mac sends the new list one time [criterion:NEW-ADDR-1].
- Given a new address, then the phone saves it with its day and uses it after a restart [criterion:NEW-ADDR-2].
- Given an address that is gone, then the phone removes it. It keeps a paused address, the address of the Session, the addresses of other local networks and the last address [criterion:NEW-ADDR-3].
- Given a list with a wrong address, of another Session or of another Mac, then the phone saves nothing [criterion:NEW-ADDR-4].
- Given an earlier app on one side or an earlier record, then pairing, Sessions and saved Macs stay as they are [criterion:NEW-ADDR-5].
- Given a Mac with addresses of two local networks, then the first screen asks Tailscale before the older one. A wake asks both, and the reason of a failure stays correct [criterion:NEW-ADDR-6].
- Given a Mac with only IPv6, then its pairing code has a routable address, and a phone connects to it. A Session teaches only a private address [criterion:NEW-ADDR-7].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| NEW-ADDR-1 | `host-new-address-list`, `host-new-address-send`, `host-new-address-tunnel`, `host-new-address-network`, `host-new-address-sign-out` | `apps/HostMacTests/HostNewAddressTests.swift` |
| NEW-ADDR-2 | `new-address-saved` | `apps/ClientAppleTests/ClientNewAddressTests.swift` |
| NEW-ADDR-3 | `new-address-rule`, `new-address-law`, `new-address-node`, `new-address-limit` | `Tests/TransportCoreTests/SavedHostAddressesTests.swift` |
| NEW-ADDR-3 | `new-address-gone`, `new-address-typed`, `new-address-networks` | `apps/ClientAppleTests/ClientNewAddressTests.swift` |
| NEW-ADDR-4 | `new-address-strict` | `Tests/TransportCoreTests/SavedHostAddressesTests.swift` |
| NEW-ADDR-4 | `new-address-refused`, `new-address-node-owner` | `apps/ClientAppleTests/ClientNewAddressTests.swift` |
| NEW-ADDR-5 | `new-address-bytes`, `new-address-direction` | `Tests/CoreProtocolTests/HostAddressProtocolTests.swift` |
| NEW-ADDR-5 | `new-address-record` | `apps/ClientAppleTests/ClientNewAddressTests.swift` |
| NEW-ADDR-6 | `new-address-dial-order` | `Tests/TransportCoreTests/SavedHostAddressesTests.swift` |
| NEW-ADDR-6 | `new-address-wake` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` |
| NEW-ADDR-6 | `new-address-reason` | `apps/ClientAppleTests/ClientNewAddressTests.swift` |
| NEW-ADDR-7 | `host-ipv6-address`, `host-ipv6-learn`, `host-ipv6-connect` | `apps/HostMacTests/HostIPv6AddressTests.swift` |
