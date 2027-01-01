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
- `HeldInputTracker.translateContentZoomKeySteps` accumulates magnification deltas against threshold `0.12` and emits Command-Plus or Command-Minus key steps (`Sources/InputEngine/HeldInputTracker.swift`).
- `MacKeyLayout.zoomPress` finds the two keys on the layout of the Mac. To enlarge, it takes `=` when that key needs fewer modifiers than `+`, and `+` in each other case. On the US layout these are `0x18` and `0x1B`.
- A step whose key is already down does nothing, and no later event brings it back. So a zoom never lifts a key that a person holds on a hardware keyboard.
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

## Scroll on the Mac

- The Host posts each scroll step with no phase, because a list of macOS adds its own coast to a scroll with phases. ADR 0028 gives the measurements and the decision.
- `ScrollSum` keeps the rest of each rounded step. So many small steps have the exact sum of the phone.
- `ScrollGate` asks one time at the start of a scroll if the pointer is on a map (`ScrollPlaceReader`, `MapRule`). It holds the steps until the answer, for 50 ms at most. A map gets the phases, and one scroll never changes its way.
- A key or a click never waits. The steps that wait go out before it, with no phase.
- A stop of the input, a locked screen or a password field drops the steps that wait.
- A list has no rubber band at its end.
- Two limits: a picture outside a list, for example in a chat, counts as a map. A map with other roles zooms, until `MapRule` knows its roles.
- A sideways scroll in Safari possibly goes back no page any more, and nobody tried Freeform (ADR 0028).
- No person felt this on a real device yet. Rows L3 and L4 of `first-day-device-walk.md` do this.

## Acceptance criteria

- Scroll active phases, momentum phases, and `contentZoom` tag 7 round-trip on the wire. Unknown phase bytes, simultaneous active and momentum phases, and non-finite floats fail with `valueOutOfRange`. Version 4 fails with `unsupportedProtocolVersion(4)` [criterion:WIRE-2].
- `CGEventInjector.makeScrollEvent` posts a pixel scroll with the exact distance. It sets the phase fields only for a step with a phase, without live event posting [criterion:SCROLL-HOST-1].
- Given a scroll and its coast, then the posted steps have the same sum, no phase and 0 empty steps [criterion:SCROLL-HOST-2].
- Given a map at the pointer, then each step of this scroll keeps its phase. Given each other place, an error or a window of Vetro, then no step has a phase [criterion:SCROLL-HOST-3].
- Given no answer in 50 ms, a key, a click or a stop, then no step waits longer or overtakes. A late answer changes nothing [criterion:SCROLL-HOST-4].
- With the native magnify flag off, `contentZoom` injects Command-Plus or Command-Minus of the layout of the Mac and 0 `.magnify` events. With the flag on, a failed `.magnify` falls back to key steps and increments `magnifyFallbackCount`. View-only, forced view-only, non-frontmost window, and pre-handshake states inject 0 events [criterion:ZOOM-HOST-1].
- A tap on the Mac picture at 2x local zoom clicks the Mac point under the finger. A held drag moves from down point to lift point. A two-finger pan sends `pointerMove` to the touch point first, then `scroll`. Three- and four-finger swipes work directly on the Mac picture. Blur, view-only, and privacy lock release held drag and emit 0 new events [criterion:TOUCH-1].
- A two-finger scroll emits began, changed, and ended phases. A fast flick steps through momentum began, changed, and ended phases. A slow or paused lift starts 0 momentum phases. Blur, view-only, privacy lock, and a new touch cancel momentum at once [criterion:MOMENTUM-1].
- A trackpad pinch emits `.contentZoom` phases with signed magnification deltas and leaves `cursorState.zoomScale` unchanged. A picture pinch updates `zoomScale` and emits 0 `.contentZoom` events. Pinch stays blocked during three- and four-finger swipes and active drags. A third finger during pinch cancels pinch and promotes retained contacts to a swipe. View-only, blur, and privacy lock emit 0 `.contentZoom` events [criterion:PINCH-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WIRE-2 | `wire-scroll-and-zoom-v5` | `Tests/CoreProtocolTests/MessageCodecLawTests.swift` | "Scroll phases and contentZoom tag 7 round-trip and invalid inputs fail" |
| WIRE-2 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |
| SCROLL-HOST-1 | `host-scroll-phase-fields` | `Tests/InputEngineTests/ScrollAndZoomInputTests.swift` | "CGEventInjector sets public scroll and momentum phase fields" |
| SCROLL-HOST-1 | `host-scroll-plain-fields` | `Tests/InputEngineTests/ScrollAndZoomInputTests.swift` | "A scroll with no phase is an exact pixel scroll of macOS" |
| SCROLL-HOST-2 | `host-scroll-sum` | `Tests/InputEngineTests/ExactScrollTests.swift` | "The steps have no phase and the sum of the phone, and an empty step posts nothing" |
| SCROLL-HOST-2 | `host-scroll-rest` | `Tests/InputEngineTests/ExactScrollTests.swift` | "A new scroll starts with no rest of the last one" |
| SCROLL-HOST-3 | `host-scroll-map` | `Tests/InputEngineTests/ExactScrollTests.swift` | "On a map, each step keeps its phase, also in the coast" |
| SCROLL-HOST-3 | `scroll-map-table` | `Tests/AccessibilityReaderTests/ScrollPlaceReaderTests.swift` | "A picture with no list and no web page around it is a map" |
| SCROLL-HOST-3 | `scroll-map-cost` | `Tests/AccessibilityReaderTests/ScrollPlaceReaderTests.swift` | "The reader stops at the first part that decides, and an error or a loop is no map" |
| SCROLL-HOST-3 | `point-kind-own-window` | `Tests/AccessibilityReaderTests/ScrollPlaceReaderTests.swift` | "Vetro never asks its own windows, and its badge hides nothing" |
| SCROLL-HOST-3 | `host-scroll-wire` | `apps/HostMacTests/HostScrollTests.swift` | "A map gets the phases of a scroll, and a list gets only its steps" |
| SCROLL-HOST-4 | `host-scroll-limit` | `Tests/InputEngineTests/ExactScrollTests.swift` | "After the limit, a scroll keeps its way, and the next one asks again" |
| SCROLL-HOST-4 | `host-scroll-order` | `Tests/InputEngineTests/ExactScrollTests.swift` | "A key or a click never waits for the answer and stays behind the scroll" |
| SCROLL-HOST-4 | `host-scroll-stop` | `Tests/InputEngineTests/ExactScrollTests.swift` | "A stop of the input drops the steps that wait" |
| SCROLL-HOST-4 | `host-scroll-lock` | `Tests/InputEngineTests/ExactScrollTests.swift` | "A lock or a password field in the wait lets no step through" |
| SCROLL-HOST-4 | `host-scroll-number` | `Tests/InputEngineTests/ExactScrollTests.swift` | "The answer for one scroll never decides the next one" |
| ZOOM-HOST-1 | `host-content-zoom-gate` | `Tests/InputEngineTests/ScrollAndZoomInputTests.swift` | "Content zoom posts Command-Plus/Minus by default and respects the gate" |
| ZOOM-HOST-1 | `content-zoom-layout` | `Tests/InputEngineTests/MacKeyLayoutTests.swift` | "The content zoom gives + or = and then - on each layout" |
| ZOOM-HOST-1 | `content-zoom-held-key` | `Tests/InputEngineTests/DrawnKeyInputTests.swift` | "A zoom step leaves out a key that a hardware keyboard holds" |
| TOUCH-1 | `picture-touch-maps-viewport` | `apps/ClientAppleTests/DirectPictureTouchTests.swift` | "Tap at 2x local zoom clicks the Mac point under the finger" |
| TOUCH-1 | `picture-touch-swipes` | `apps/ClientAppleTests/DirectPictureTouchTests+Swipes.swift` | "Mac picture supports three- and four-finger swipes" |
| MOMENTUM-1 | `scroll-momentum-phases` | `apps/ClientAppleTests/ScrollMomentumTests.swift` | "Fast flick emits active phases then coasts through momentum phases" |
| PINCH-1 | `trackpad-content-pinch` | `apps/ClientAppleTests/ContentZoomPinchTests.swift` | "Trackpad pinch emits contentZoom phases with unchanged local zoom" |
| PINCH-1 | `pinch-yields-to-swipes` | `apps/ClientAppleTests/ContentZoomPinchTests.swift` | "Trackpad pinch yields to multi-finger swipes" |
| PINCH-1 | `pinch-promotes-to-swipe` | `apps/ClientAppleTests/ContentZoomPinchTests.swift` | "Trackpad pinch cancels and promotes to swipe on third finger" |

## Formal model

- `formal/ExactScroll.tla` models the steps of a scroll, the one question, the time limit, a key and a stop. No step gets lost, nothing overtakes, one scroll keeps its way, and only a map has phases.
- `formal/HostInputSafety.tla` models the Host input gate across active Session state, view-only, forced view-only, and Accessibility trust.
- `NoInjectionWhenBlocked` holds: no scroll, pointer, key, or zoom action injects when the Session is inactive, view-only, forced view-only, or untrusted.
- `NoStuckInputsWhenInactiveOrViewOnly` and `ForcedViewOnlyDisablesInput` hold across disconnect, revocation, stop hosting, and Accessibility loss.
- The model has no viewport geometry, deceleration curves, or pinch scales. The Client touch, momentum, pinch, and Host tests cover them.
