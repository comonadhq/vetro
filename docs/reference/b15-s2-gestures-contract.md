# B15/S2 Direct Picture Touch, Scroll Momentum, and Content Pinch Contract

This document gives the facts of the B15/S2 code, each with its file.
It maps the criteria of B15/S2 to automated controls.
The plan in `docs/plans/vetro-v1/B15.md`, ADR 0007, and ADR 0011 record the decisions of this change.

## Wire protocol version 5

- `InputEvent.scroll` carries `ScrollGesturePhase` as two phase bytes: `scrollPhaseByte` and `momentumPhaseByte` (`Sources/CoreProtocol/InputEvent.swift`).
- `ScrollPhase` defines raw values 1 to 5 (`began`, `changed`, `ended`, `cancelled`, `mayBegin`).
- `ScrollMomentumPhase` defines raw values 1 to 3 (`began`, `changed`, `ended`).
- `ScrollGesturePhase.decode` rejects unknown phase bytes and rejects nonzero active and momentum phase bytes together with `ProtocolError.valueOutOfRange`.
- `InputEvent.contentZoom(phase:magnificationDelta:)` uses tag 7 with `ContentZoomPhase` raw values 1 to 4 and a finite float delta.
- `ControlMessage.currentProtocolVersion` is 5 (`Sources/CoreProtocol/ControlMessage.swift`).
- Live QUIC and Dual-WSS connections verify `currentProtocolVersion` in the Noise readiness tag, before `hello` or `welcome`.
- Host `hello` and Client `welcome` keep the exact match rule, so a version 4 peer fails with `ProtocolError.unsupportedProtocolVersion(4)`.
- ADR 0011 records protocol version 5, the scroll phase bytes, and tag 7 (`docs/adr/0011-protocol-versions-for-v1-features.md`).

## Host scroll phases, content zoom, and MagnifyEventSPI

- `CGEventInjector.makeScrollEvent` sets public `CGEventField.scrollWheelEventScrollPhase` and `CGEventField.scrollWheelEventMomentumPhase` for active, momentum, and none phases (`Sources/InputEngine/EventInjector.swift`).
- `HeldInputTracker.translateContentZoomKeySteps` accumulates magnification deltas against threshold `0.12` and emits Command-Plus (`0x18`) or Command-Minus (`0x1B`) key steps (`Sources/InputEngine/HeldInputTracker.swift`).
- `InputEngine` defaults `enableNativeMagnifyEvents` to `false` (`Sources/InputEngine/InputEngine.swift`).
- With the flag off, `contentZoom` injects Command-Plus or Command-Minus key steps and 0 `.magnify` actions.
- With the flag on, `InputEngine` tries `.magnify` through `MagnifyEventSPI` (`Sources/InputEngine/MagnifyEventSPI.swift`).
- `MagnifyEventSPI.makeMagnifyEvent` stays inside macOS-only `InputEngine`, checks `NSEvent(cgEvent:)` at run time, and returns `nil` on mismatch.
- When native magnify fails, `InputEngine` increments `magnifyFallbackCount`, records `lastMagnifyFallbackReason`, and falls back to key steps.
- `HostSessionController` defaults `enableNativeMagnifyEvents` to `false`, and only live launch in `HostAppBootstrap` reads `uk.co.comonad.vetro.host.enableNativeMagnifyEvents` (`apps/HostMac/VetroHostApp.swift`).
- Every scroll and content zoom event passes `InputEngine.validateInputGate` and focused window validation (`Sources/InputEngine/InputEngine+SurfaceSafety.swift`).
- ADR 0007 records the Host-only `MagnifyEventSPI` and the B14 lock shim with 0 symbols in the iOS Client binary (`docs/adr/0007-virtual-display-and-media-channels.md`).

## Client direct touch, scroll momentum, and trackpad pinch

- `DirectPictureTouchEngine` maps taps, held drags, and two-finger pans through `PredictedCursorState.normalizedPoint` without shifting the local zoom viewport (`apps/ClientApple/Input/DirectPictureTouchEngine.swift`).
- A two-finger pan on the picture sends `pointerMove` to the mapped centroid before the first `scroll` event.
- `IndirectPointerCaptureUIView` routes direct finger touches to `DirectPictureTouchEngine` and keeps local picture pinch on `zoomScale` (`apps/ClientApple/UI/IndirectPointerCaptureView.swift`).
- `ScrollVelocityTracker` and `ScrollMomentumCoast.stepMomentum` track scroll velocity and step exponential deceleration through momentum phases (`apps/ClientApple/Input/ScrollMomentumCoast.swift`).
- `TrackpadGestureEngine` and `DirectPictureTouchEngine` emit `.active(.began)`, `.active(.changed)`, and `.active(.ended)` scroll phases and start a coast only on fast lifts.
- `WorkspaceStore` cancels active scroll momentum on blur, view-only, Face ID privacy lock, disconnect, and new touch-down (`apps/ClientApple/State/WorkspaceStore+ScrollMomentum.swift`).
- `ContentZoomPinchTracker` converts trackpad pinch scale changes into signed logarithmic `.contentZoom` deltas (`apps/ClientApple/Input/ContentZoomPinchTracker.swift`).
- `TrackpadControlUIView` installs a pinch recognizer that sends `.contentZoom` while `cursorState.zoomScale` stays unchanged (`apps/ClientApple/UI/TrackpadSurfaceView.swift`).

## Acceptance criteria

- Scroll active phases, momentum phases, and `contentZoom` tag 7 round-trip on the wire. Unknown phase bytes, simultaneous active and momentum phases, and non-finite floats fail with `valueOutOfRange`. Version 4 fails with `unsupportedProtocolVersion(4)` [criterion:WIRE-2].
- `CGEventInjector.makeScrollEvent` sets `scrollWheelEventScrollPhase` and `scrollWheelEventMomentumPhase` for active, momentum, and none phases without live event posting [criterion:SCROLL-HOST-1].
- With the native magnify flag off, `contentZoom` injects Command-Plus (`0x18`) or Command-Minus (`0x1B`) and 0 `.magnify` events. With the flag on, a failed `.magnify` falls back to key steps and increments `magnifyFallbackCount`. View-only, forced view-only, non-frontmost window, and pre-handshake states inject 0 events [criterion:ZOOM-HOST-1].
- A tap on the Mac picture at 2x local zoom clicks the Mac point under the finger. A held drag moves from down point to lift point. A two-finger pan sends `pointerMove` to the touch point first, then `scroll`. Three- and four-finger swipes work directly on the Mac picture. Blur, view-only, and privacy lock release held drag and emit 0 new events [criterion:TOUCH-1].
- A two-finger scroll emits began, changed, and ended phases. A fast flick steps through momentum began, changed, and ended phases. A slow or paused lift starts 0 momentum phases. Blur, view-only, privacy lock, and a new touch cancel momentum at once [criterion:MOMENTUM-1].
- A trackpad pinch emits `.contentZoom` phases with signed magnification deltas and leaves `cursorState.zoomScale` unchanged. A picture pinch updates `zoomScale` and emits 0 `.contentZoom` events. Pinch stays blocked during three- and four-finger swipes and active drags. A third finger during pinch cancels pinch and promotes retained contacts to a swipe. View-only, blur, and privacy lock emit 0 `.contentZoom` events [criterion:PINCH-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WIRE-2 | `wire-scroll-and-zoom-v5` | `Tests/CoreProtocolTests/MessageCodecLawTests.swift` | "Scroll phases and contentZoom tag 7 round-trip and invalid inputs fail" |
| WIRE-2 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |
| SCROLL-HOST-1 | `host-scroll-phase-fields` | `Tests/InputEngineTests/ScrollAndZoomInputTests.swift` | "CGEventInjector sets public scroll and momentum phase fields" |
| ZOOM-HOST-1 | `host-content-zoom-gate` | `Tests/InputEngineTests/ScrollAndZoomInputTests.swift` | "Content zoom posts Command-Plus/Minus by default and respects the gate" |
| TOUCH-1 | `picture-touch-maps-viewport` | `apps/ClientAppleTests/DirectPictureTouchTests.swift` | "Tap at 2x local zoom clicks the Mac point under the finger" |
| TOUCH-1 | `picture-touch-swipes` | `apps/ClientAppleTests/DirectPictureTouchTests+Swipes.swift` | "Mac picture supports three- and four-finger swipes" |
| MOMENTUM-1 | `scroll-momentum-phases` | `apps/ClientAppleTests/ScrollMomentumTests.swift` | "Fast flick emits active phases then coasts through momentum phases" |
| PINCH-1 | `trackpad-content-pinch` | `apps/ClientAppleTests/ContentZoomPinchTests.swift` | "Trackpad pinch emits contentZoom phases with unchanged local zoom" |
| PINCH-1 | `pinch-yields-to-swipes` | `apps/ClientAppleTests/ContentZoomPinchTests.swift` | "Trackpad pinch yields to multi-finger swipes" |
| PINCH-1 | `pinch-promotes-to-swipe` | `apps/ClientAppleTests/ContentZoomPinchTests.swift` | "Trackpad pinch cancels and promotes to swipe on third finger" |

## Formal model

- `formal/HostInputSafety.tla` models the Host input gate across active Session state, view-only, forced view-only, and Accessibility trust.
- `NoInjectionWhenBlocked` holds: no scroll, pointer, key, or zoom action injects when the Session is inactive, view-only, forced view-only, or untrusted.
- `NoStuckInputsWhenInactiveOrViewOnly` and `ForcedViewOnlyDisablesInput` hold across disconnect, revocation, stop hosting, and Accessibility loss.
- The model has no viewport geometry, deceleration curves, or pinch scales. The Client touch, momentum, pinch, and Host tests cover them.
