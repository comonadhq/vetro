# B05/S1 Vetro Display, Multi-Monitor Switcher, and Focus Window Contract

This document maps the criteria of B05/S1 to automated Swift Testing controls.

## Acceptance criteria

- Host persists each monotonic serial before `Vetro Display` creation, never fabricates bounds, and enters `.unavailable` on zero displays or denial [criterion:VD-CREATE-1].
- Live `Vetro Display` switches between viewport aspect and 16:10 Retina keep `displayID` and `Session`, and rejected apply keeps the earlier mode [criterion:VD-MODE-1].
- Host pushes `displaysUpdated` and correlates switches by `requestID`, while Client bounds pending state without optimistic confirmation and fences superseded replies [criterion:VD-SWITCH-1].
- Focus Window validates advertised and live window identity, maps content pixels, drops padding or occluded hits, and falls back on window loss [criterion:VD-FOCUS-1].
- Surface changes release held inputs (`InputReleaseReason.surfaceChanged`) and close the input gate, and Dual-WSS input waits for authoritative confirmation and presented video [criterion:VD-INPUT-1].
- View-Only allows passive viewing without HID while `Vetro Display` mutations fail, shutdown frees virtual leases within 750 ms, and reconnect restores `Vetro Display` [criterion:VD-POLICY-1].
- Protocol v2 rejects `protocolVersion != 2` with `.unsupportedProtocolVersion`, retires `UInt64.max` counters without wrap, and ships zero SPI in iOS `VetroClient` binaries [criterion:VD-PROTO-1].
