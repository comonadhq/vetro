# The encryption core

This contract gives the facts of issue #140. ADR 0001 records the decisions.

## One prologue for each transport

- The prologue is a fixed text that both sides mix into the handshake. A different prologue makes the handshake fail.
- QUIC uses `vetro-quic-v1`. It serves the local network and Tailscale.
- Dual-WSS uses `vetro-dual-wss-v1`. It serves both kinds of Cloudflare Tunnel.
- The Host takes the prologue from the listener that got the message (`PeerTransportKind.noisePrologue`). So a message from a tunnel cannot open a handshake on the local network, where the Host asks no question.
- This covers pairing, reconnect, the connection check and the quick action.

## A Client or a Host with an earlier build

- No public release has the earlier prologue, so the Host does not accept it on a tunnel.
- On the local network and over Tailscale, an earlier build still works, because the prologue of QUIC did not change.
- Over a tunnel, an earlier build on one side gets the answer for a wrong key. The person updates both apps, or connects one time on the local network.

## Acceptance criteria

- Given a first message of one transport, then a listener of the other transport refuses it [criterion:CRYPTO-CORE-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| CRYPTO-CORE-1 | `transport-separation` | `Tests/NetworkAdaptersTests/TransportSeparationTests.swift` |
