# 0019. A phone learns each new address of its Mac inside the Session

Status: Accepted
Date: 2026-12-25
Ticket: #285
Supersedes: none
Amends: none

## Context

A phone knows only the addresses of the pairing code. After a new Tailscale sign-in or a new tunnel, the person must scan a new code at the Mac. A person who is away cannot do this.

An address can go away for two reasons. The owner stops to use it, or the network of the Mac has a problem. A list of the present addresses looks the same in both cases.

## Decisions

### D1. The Mac sends its list only inside the encrypted Session

The phone accepts a list only from the Mac whose key it saved, and only for the Session that is open. A new address proves nothing. The phone asks for the key of the Mac on each address, as before.

### D2. The Mac names each kind that only has a pause

The list has the present addresses and the kinds that still belong to the Mac but have no address now. The phone removes a Tailscale address or a tunnel only when it is gone from the list and its kind has no pause.

### D3. The phone keeps the address of the Session, a typed address and the last address

A wrong or an empty list then never takes the last way to the Mac away. The Mac cannot know an address that a person typed, so its list says nothing about it.

### D4. Only a Session in the local network changes the local addresses

An address of the local network belongs to one network, and the Mac cannot know the network of the phone. A Mac in the office must not take its address at home away. The address of the Session comes first, then the new one, and at most two others stay. A higher limit costs more time on dead addresses. A new connection tries the older ones only after Tailscale and the tunnel, because each dead address costs 5 seconds. After a lost Session, the order of ADR 0002 stays, because the phone then asks the addresses almost at the same time.

> Amended 2026-12-25: `#291` lets a new connection ask all addresses at almost the same time, as a reconnect does. The order of ADR 0002 now holds for both, and a dead address no longer costs 5 seconds. The contract is `docs/reference/first-answer-contract.md`.

### D5. The Mac teaches only a private address of the local network

The first dial of a phone has no question to the person. A network that gives the Mac a public address must not choose a server that each phone then calls.

## Domain and effects

Terms. Host, Client, Pairing, Session

```domain
context Client
agg  PairedMac @ apps/ClientApple/Security/ClientKeychainStore.swift: PairedHostRecord
inv  AL1 PairedMac: only the owner of the Mac removes a Tailscale address or a tunnel, and only a newer local address removes a local one
cap  PairedHostStore [fs-write] @ apps/ClientApple/Security/ClientKeychainStore+NewAddresses.swift: learnAddresses(write)
law  L1 AL1 a list with a pause for a kind removes no address of this kind   check: prop new-address-rule
law  L2 AL1 a list of a Session outside the local network changes no local address   check: prop new-address-rule
```

## Consequences

- A tunnel that the owner only turned off stays in the phone. The phone tries it and loses some seconds. The person needs no new Session at home when the tunnel is on again.
- An attacker who blocks Tailscale or a tunnel for the Mac cannot make the phone forget the address.
- The kinds are part of the wire format. A new kind of address needs a new bit.

## Alternatives considered

- Remove each address that is not in the list. Rejected because a short network problem then takes the address away, and the person learns it only when they are not at home.
- Never remove an address. Rejected because the phone then tries more and more dead names, and an old name of a tunnel can belong to another person later.
- Ask a server for the addresses. Rejected because Vetro has no server that knows the Macs of a person.
