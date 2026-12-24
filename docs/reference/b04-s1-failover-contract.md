# B04/S1 Failover, Probe Safety, Dual-WSS Teardown, and Tunnel Congestion Contract

This document maps the criteria of B04/S1 to automated Swift Testing controls.

## Acceptance criteria

- Client reconnects in `LAN -> Tailscale -> Cloudflare` order on LAN loss, keeps live Bonjour, preserves remote Sessions on Wi-Fi return, and updates banners [criterion:FO-ORDER-1].
- Client closes failed post-probe candidates, tries remaining routes in the cycle, and waits on exhaustion until an eligible path change resets backoff [criterion:FO-ORDER-2].
- Client invalidates stale recovery on host switch, lock, revocation, `.hostBusy`, or the end of a plan, and scopes Access errors. With no plan it opens 0 sockets [criterion:FO-ORDER-3].
- Concurrent probes cancel lower-ranked checks with 0 leaked sockets or duplicate sessions, and reclaim abandoned probe binds within 10 seconds [criterion:FO-PROBE-1].
- Abrupt or silent `/v1/ws/control` drops or fatal `/v1/ws/media` errors close both Dual-WSS lanes within 3 seconds and release held Host inputs [criterion:FO-WSS-DROP-1].
- Host serializes `inputEngine.endSession`, flushes pending input releases before replacement input, and blocks late old-session callbacks [criterion:FO-WSS-DROP-2].
- Under 2 percent bidirectional Dual-WSS loss, Host adapts bitrate, fences encoder updates, recovers with a keyframe, and holds click p95 under 80 ms [criterion:FO-CONG-1].

## Formal model

- `formal/TransportFailoverSafety.tla` models a plan that a person buys and that ends (`docs/reference/b11-s3-one-plan-contract.md`).
- `SessionNeedsPlan` holds that a failover with no plan starts no probe and installs no route.
- `OrderedRoutePriority`, `SymmetricTeardownAndInputRelease`, `EpochFencedCongestion`, and `DroppedInputsEventuallyRelease` remain checked under TLC with one worker.
