# B04/S1 Failover, Probe Safety, Dual-WSS Teardown, and Tunnel Congestion Contract

This document maps the criteria of B04/S1 to automated Swift Testing controls.

## Acceptance criteria

- Client reconnects in `LAN -> Tailscale -> Cloudflare` order on LAN loss, keeps live Bonjour, preserves remote Sessions on Wi-Fi return, and updates banners [criterion:FO-ORDER-1].
- Client closes failed post-probe candidates, tries remaining routes in the cycle, and waits on exhaustion until an eligible path change resets backoff [criterion:FO-ORDER-2].
- Client invalidates stale recovery on host switch, lock, revocation, `.hostBusy`, or downgrade, and scopes Access errors. On Free it opens remote sockets only for the tailnet route of the included Host [criterion:FO-ORDER-3].
- Concurrent probes cancel lower-ranked checks with 0 leaked sockets or duplicate sessions, and reclaim abandoned probe binds within 10 seconds [criterion:FO-PROBE-1].
- Abrupt or silent `/v1/ws/control` drops or fatal `/v1/ws/media` errors close both Dual-WSS lanes within 3 seconds and release held Host inputs [criterion:FO-WSS-DROP-1].
- Host serializes `inputEngine.endSession`, flushes pending input releases before replacement input, and blocks late old-session callbacks [criterion:FO-WSS-DROP-2].
- Under 2 percent bidirectional Dual-WSS loss, Host adapts bitrate, fences encoder updates, recovers with a keyframe, and holds click p95 under 80 ms [criterion:FO-CONG-1].

## Formal model

- `formal/TransportFailoverSafety.tla` models `allowedRoutes` for each Host (`included` and `extra`) across `free`, `personal`, and `selfBuilt` tiers matching `routeAccess` in `Sources/TransportCore/RouteAccess.swift`.
- `DisallowedRoutesNeverDialed` holds that failover never dials or installs a route outside `allowedRoutes[activeHost]`.
- On `free`, the `included` Host allows LAN (`1`) and Tailscale (`2`) and denies Cloudflare (`3`, `4`).
- On `free`, the `extra` Host allows LAN (`1`) only. On `personal` and `selfBuilt`, each Host allows all four routes.
- `OrderedRoutePriority`, `SymmetricTeardownAndInputRelease`, `EpochFencedCongestion`, and `DroppedInputsEventuallyRelease` remain checked under TLC with one worker.
