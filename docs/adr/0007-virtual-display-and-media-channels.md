# 0007. Vetro Host isolates virtual display SPI and upgrades CoreProtocol to v2 media surfaces

Status: Accepted
Date: 2026-12-03
Ticket: #14
Supersedes: none
Amends: none
Amended by: 0009

## Context

Headless Macs often lack a physical display or present low-resolution fallback modes. Users need monitor switching, Focus Window capture, system audio, dictation, clipboard sync, file drop, and app shortcuts inside one Session. Existing `CoreProtocol` v1 messages reject trailing bytes and unknown tags. The media lane uses one overwriting video slot that drops non-video frames. `CGVirtualDisplay` uses private `CoreGraphics` symbols. Developer ID `VetroHost` must isolate SPI access behind a runtime fallback and keep StoreKit binaries free of private symbols.

## Decisions

### D1. Vetro Host isolates CGVirtualDisplay behind a runtime-checked Objective-C shim and physical fallback

Developer ID `VetroHost` embeds `VirtualDisplaySPI` and `VirtualDisplayRuntime`. `VirtualDisplaySPI` resolves `CGVirtualDisplay` classes with `NSClassFromString` and checks selectors before object creation, so missing SPI never crashes launch. The `VetroDisplayManager` actor owns the non-Sendable display object and reserves `5120x3200` backing pixels once. It switches live between Client viewport aspect ratio and 16:10 Retina (`1920x1200` points) through `apply(_:)` on the same `displayID`. A failed `apply(_:)` keeps the earlier mode without recreating the display.

`VetroDisplayManager` persists monotonic serial numbers before each creation attempt and never reuses a serial after a failed init. On Client disconnect, Stop Hosting, or Host quit, Host releases the display lease once. Quit uses `applicationShouldTerminate` with `.terminateLater` and waits up to 750 ms for asynchronous WindowServer removal. `VetroHost` ships only as a Developer ID macOS app (`ADR 0006`). iOS StoreKit targets (`VetroClient`) exclude `VirtualDisplaySPI` and `VirtualDisplayRuntime`, and tests or SPI-unavailable Hosts run `PhysicalDisplayOnly`.

### D2. CoreProtocol upgrades cleanly to protocolVersion 2 with surface-token input authority and separated media queues

Pre-v1.0 `CoreProtocol` upgrades directly to `protocolVersion = 2` and migrates every caller in this repository. Host `hello` and Client `welcome` reject version mismatches with `.unsupportedProtocolVersion`. `InputEngine` alone owns accepted surface geometry (`InputSurfaceGeometry`), held inputs, and `SurfaceToken(sessionID, revision)`. Target switches, window moves or resizes, inactive callbacks, and switch failures synchronously close the input gate and advance `SurfaceToken`. They release held inputs with `InputReleaseReason.surfaceChanged` and drop stale-token or video-padding clicks.

Each transport direction keeps one media cipher writer over separated plaintext queues. `.video` uses a 1-slot keyframe latch, `.audio` uses a 6-packet 48 KiB Opus ring, and `.bulk` uses a reliable 8-frame 128 KiB FIFO. The writer serves queues in `1:2:1` weighted order. System audio runs foreground-only and auto-mutes on background or Privacy Lock.

## Domain and effects

Terms. Host, Client, Session, Vetro Display, Focus Window, Dual-WSS, Entitlement Mode

```domain
context Host
agg  DisplaySurface @ Sources/InputEngine/SurfaceInputSafety.swift: InputSurfaceState
inv  VD1 DisplaySurface: injected input requires the active SurfaceToken and unchanged live geometry
inv  VD2 DisplaySurface: capture switch, window move or closure, or switch failure releases held inputs and closes the gate
cap  VirtualDisplayPort [env] @ Sources/VirtualDisplayRuntime/VetroDisplayManager.swift: configure(write), release(write)
cap  SurfaceCapturePort [env] @ Sources/CapturePipeline/CaptureSurfaceCoordinator.swift: replaceTarget(write), stop(write)
step resolveRetinaMode : VirtualDisplayRequest -> RetinaDisplayMode
step configureVirtualDisplay : RetinaDisplayMode -> Eff<VirtualDisplayPort.configure, VirtualDisplayError, VirtualDisplayResolution>
flow activateVirtualDisplay = resolveRetinaMode >=> configureVirtualDisplay
law  L1 VD1 stale tokens, video padding clicks, and moved windows reject input cleanly   check: tsc
law  L2 VD2 failed switches and closed windows leave zero held inputs and clear surface state   check: tsc
law  L3 SurfaceCapturePort replaces display and window targets after synchronous input release   check: tsc
law  L4 VirtualDisplayPort live mode apply keeps Session and display ID and shutdown frees virtual lease   check: tsc
rung R3
```

## Consequences

- Headless Macs gain crisp HiDPI virtual displays matched to phone and iPad aspect ratios while preserving physical-display fallback when macOS changes private SPI.
- StoreKit and iOS builds stay clean of private `CoreGraphics` symbols and background audio entitlements.
- Older v1 beta builds must update to protocol v2 rather than mixing v1 and v2 grammar paths.
- Focus Window clicks fail closed on observable window movement, padding, or closure instead of injecting into adjacent windows.

## Alternatives considered

- Pure Swift `NSClassFromString` with KVC and `unsafeBitCast`. Rejected because untyped casts spread SPI assumptions into Swift actors and hide selector checks.
- Dual v1 and v2 protocol grammar with a pairing URI `sv=2` hint. Rejected because Vetro is pre-v1.0 and dual grammar adds maintenance complexity with no public v1 user base.
- Single shared media drop queue across video, audio, and bulk file transfers. Rejected because dropping video or audio frames can corrupt reliable file transfers or evict recovery keyframes.

> Amended 2026-12-06: `VetroHost` isolates two more private macOS bridges behind runtime checks (B15 D17).
> First, `MagnifyEventSPI` in macOS-only `InputEngine` builds magnify events from private `CGEvent` fields 55, 110, 113, and 132.
> It stays behind a Host flag that is off by default.
> It checks `NSEvent(cgEvent:)` at run time and falls back to Command-Plus or Command-Minus steps if that check fails.
> Second, the B14 lock shim checks the macOS lock function at run time and falls back to the lock shortcut.
> Both stay in the Developer ID Host only, with 0 symbols in the iOS Client binary.

> Amended 2026-12-24: the Vetro Display takes the shape and the text size that the Client asks for (`B20` D19, D20).
> The Client calculates the size and sends two pixels for each Mac point. The Host keeps that shape inside its limits, and it captures the display at its real pixels.
> The Client sends no 16:10 request now. The Host still accepts one from an earlier Client.
> A display change on the Mac waits while a surface request is open, and one check runs after the answer.
> `docs/reference/b20-s2-device-display-contract.md` holds the rules.

> Amended 2026-12-24: the Host can make each Mac screen a mirror of the Vetro Display (`B20/S5`, `#242`).
>
> - The function is off. Only a key in the defaults of the Mac app turns it on, until a report on a real Mac passes.
> - A second process holds the mirror, with the display change that macOS keeps only for the life of that process. A pipe tells it about each end of the Host, also after `kill -9`. It then asks macOS for the saved layout.
> - The driver closes the pipe before each release of the Vetro Display and waits 300 ms at most for the return.
> - Rejected: a mirror in the Host itself, because no code of the Host runs after `kill -9`. Also rejected: a change for the login session, because it outlives a crash.
