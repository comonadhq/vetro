# B01/S1 Encrypted LAN QUIC and Build Contract

This document maps the criteria of B01/S1 to automated Swift Testing controls.

## Acceptance criteria

- Given `Package.swift` and `project.yml`, when `XcodeGen` and `swift test` run, then default and `VETRO_DISABLE_BILLING` builds pass [criterion:B01-BUILD-1].
- Given loopback `HostQuicServer` and `ClientQuicTransport`, when `Pairing` and reconnect run, then `WireFrame` messages round-trip encrypted with matching SAS [criterion:B01-QUIC-1].
- Given an unknown key, expired PSK, replayed PSK, or second `Client`, then `HostQuicServer` returns a typed error and same-key reconnect preempts [criterion:B01-AUTH-1].
- Given a Keychain write error or peer revocation, then `Pairing` rolls back with zero saved peers or closes the active `Session` [criterion:B01-PEER-1].
