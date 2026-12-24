# The encryption core

This contract gives the facts of issues #140 and #141. ADR 0001 records the decisions.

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

## Keys in memory

- `CryptoNoise` keeps each private key, chaining key and cipher key in a CryptoKit type. CryptoKit clears such a key when the last copy goes.
- A handshake holds its secrets inside its steps. The last step has none, so a finished handshake keeps no private key, one-time key or chaining key (`Sources/CryptoNoise/HandshakeState.swift`).
- A cipher always has a full key. No code path returns a message without encryption (`Sources/CryptoNoise/CipherState.swift`).
- The derived keys did not change. A test holds the known values of the code, the control keys, the media keys and the second connection.

## What Swift cannot promise

- The one-time key of a Pairing is also text in the QR code, so it stays in normal memory for up to 120 seconds.
- Swift does not clear copies on the stack, results of HMAC, and data that the Keychain returns.
- A Session copies its keys to its send and its receive path. CryptoKit clears a key after the last copy goes, at the end of the Session.

## Formal model

- `formal/EncryptionCoreSafety.tla` has a message that an attacker moves to another listener, and a handshake that ends.

## Acceptance criteria

- Given a first message of one transport, then a listener of the other transport refuses it [criterion:CRYPTO-CORE-1].
- Given a finished handshake, then it holds no secret [criterion:CRYPTO-CORE-2].
- Given a key that is missing or not 32 bytes long, then no cipher exists [criterion:CRYPTO-CORE-3].
- Given the same handshake as before, then each derived key has the same value [criterion:CRYPTO-CORE-4].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| CRYPTO-CORE-1 | `transport-separation` | `Tests/NetworkAdaptersTests/TransportSeparationTests.swift` |
| CRYPTO-CORE-2 | `finished-handshake-forgets` | `Tests/CryptoNoiseTests/KeyDerivationTests.swift` |
| CRYPTO-CORE-3 | `cipher-needs-key` | `Tests/CryptoNoiseTests/KeyDerivationTests.swift` |
| CRYPTO-CORE-4 | `key-derivation-known` | `Tests/CryptoNoiseTests/KeyDerivationTests.swift` |
