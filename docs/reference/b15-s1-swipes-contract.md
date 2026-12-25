# B15/S1 Three- and Four-Finger Swipes Contract

This document gives the facts of the B15/S1 code, each with its file.
It maps the criteria of B15/S1 to automated controls.
The plan in `docs/plans/vetro-v1/B15.md` and ADR 0011 record the decisions of this change.

## Pure shortcut table and InputEngine gate

- `SystemShortcutTable.systemShortcut(for:)` maps each shortcut-backed `SystemAction` to its macOS virtual keycode and modifier flags (`Sources/InputEngine/SystemShortcutTable.swift`).
- Spotlight uses 49 with Command, and App Switcher uses 48 with Command. Mission Control uses 126 with Control, Previous Space uses 123, and Next Space uses 124.
- `appExpose` maps to 125 with Control, `showDesktop` maps to 103 with no modifiers, and `showApps` maps to `nil`.
- `HeldInputTracker` translates a shortcut-backed `SystemAction` into key-down, key-up, and (when modifiers are non-empty) a modifier clear event (`Sources/InputEngine/HeldInputTracker.swift`).
- `HeldInputTracker` translates `.systemAction(.showApps)` to `InjectedHIDAction.openAppsView`.
- A key event has `maskSecondaryFn` and `maskNumericPad` only when the key itself has them, such as an arrow key, F11, Home or a keypad key. `CGEventInjector.ownFlags` reads them from an event with a private source.
- A new key event also has the flags of each key that is down on the Mac at that moment. `CGEventInjector.keyEventFlags` takes only `maskNonCoalesced` from them and adds the modifiers of the Client (`Sources/InputEngine/EventInjector+KeyFlags.swift`).
- `CGEventInjector` removes `postSystemShortcut` and `InjectedHIDAction.systemShortcut`, and handles `.openAppsView` by opening `/System/Applications/Apps.app` with `NSWorkspace.shared.open(_:)` (`Sources/InputEngine/EventInjector.swift`).
- Every `SystemAction`, including `.showApps`, passes through `InputEngine.validateInputGate` (`Sources/InputEngine/InputEngine.swift`). View-only, forced view-only, and pre-handshake states throw and inject 0 actions.

## Wire protocol version 4

- `SystemAction` defines raw values 1 to 8, adding `appExpose = 6`, `showDesktop = 7`, and `showApps = 8` (`Sources/CoreProtocol/InputEvent.swift`).
- `InputEvent.decode` accepts raw values 1 to 8 and throws `ProtocolError.valueOutOfRange` for 0 and 9.
- `ControlMessage.currentProtocolVersion` is 4 (`Sources/CoreProtocol/ControlMessage.swift`).
- Live QUIC and Dual-WSS connections verify `currentProtocolVersion` in the Noise readiness tag (`Sources/NetworkAdapters/HandshakeWireCodec.swift`), before `hello` or `welcome`.
- Host `hello` and Client `welcome` also keep the exact match rule for version numbers, so a version 3 peer fails with `ProtocolError.unsupportedProtocolVersion(3)`.
- `MacKeyboardLayout` keeps the five baseline actions on the `fn` layer (`apps/ClientApple/UI/Deck/MacKeyboardLayout.swift`). The three new swipe actions add no keys there.
- ADR 0011 records protocol version 4, raw values 6 to 8, and the wire reservations of M3 and M4 (`docs/adr/0011-protocol-versions-for-v1-features.md`).

## Client three- and four-finger swipes

- `TrackpadGestureEngine.Mode.swipePending(fingerCount:startCentroid:)` records the active finger count and start centroid (`apps/ClientApple/Input/TrackpadGestureEngine.swift`).
- When a finger lands or lifts with 3 or more contacts down, `TrackpadGestureEngine` restarts the pending swipe from the new centroid (`apps/ClientApple/Input/TrackpadGestureEngine+Transitions.swift`).
- When contacts drop below 3 during a pending swipe, the engine returns to `.idle`.
- `TrackpadGestureEngine` promotes staggered contacts from `.singleFingerMove`, `.holdCueArmed`, `.twoFingerCandidate`, `.twoFingerScroll`, and early `.dragging` into `.swipePending`. It cancels any open scroll phase and releases the left button (`apps/ClientApple/Input/TrackpadGestureEngine+Transitions.swift`).
- `DirectPictureTouchEngine` runs three- and four-finger swipes directly on the Mac picture, promotes staggered scroll or early drag contacts cleanly, and shares `TrackpadGestureEngine.detectSwipe` (`apps/ClientApple/Input/DirectPictureTouchEngine.swift`).
- `TrackpadGestureEngine.detectSwipe(fingers:from:to:)` maps 3 fingers at 48 pt or more to `.spaceRight` (left), `.spaceLeft` (right), `.missionControl` (up), and `.appExpose` (down).
- `detectSwipe` maps 4 fingers at 48 pt or more to `.showApps` (up), `.showDesktop` (down), `.spaceRight` (left), and `.spaceLeft` (right). Five or more fingers emit `.none`.
- After one action emits, the engine enters `.swipeCommitted` until all contacts lift, so one gesture emits at most one action and 0 haptics.
- `TrackpadControlUIView`, `IndirectPointerCaptureUIView`, and `PhysicalKeyboardResponderView` return `.none` from `editingInteractionConfiguration` and defer system edge gestures on the connected workspace.
- Both surfaces block pinch during three- or four-finger swipes and active drags. They retain contacts during pinch to cancel and promote on a third finger.

## Acceptance criteria

- Through `InputEngine.handleInput`, Mission Control posts key 126 with Control, and Spaces post 123 and 124 with Control. Spotlight posts 49 and `appSwitcher` posts 48, both with Command. `CGEventInjector.makeKeyEvent` preserves `maskSecondaryFn` and `maskNumericPad` on arrow and function shortcuts. `postSystemShortcut` and `InjectedHIDAction.systemShortcut` have 0 uses [criterion:SHORTCUT-1].
- App Exposé posts key 125 with Control and 0 key 48 events. Show Desktop posts key 103 with `maskSecondaryFn`. The Apps action emits `.openAppsView` through the `InputEngine` gate. In view-only, forced view-only, and pre-handshake states, the Apps action injects 0 events [criterion:SHORTCUT-2].
- 3 fingers down, a fourth finger 200 pt away, and a 1 pt move emit 0 actions. A lift from 4 fingers to 3 and a 1 pt move also emit 0 actions. 3 remaining fingers that move 64 pt emit 1 action. Staggered finger contacts from pointer move or two-finger scroll promote to swipe and cancel any open scroll phase [criterion:SWIPE-1].
- A three-finger swipe of 64 pt down emits `appExpose` and 0 `appSwitcher`. Up emits `missionControl`, left emits `spaceRight`, and right emits `spaceLeft`. Four fingers up emit `showApps`, down emit `showDesktop`, left emit `spaceRight`, and right emit `spaceLeft`. Each swipe emits at most 1 action and 0 haptics [criterion:SWIPE-2].
- All 16 `SystemAction` values round-trip on the wire, and raw values 0 and 17 fail with `valueOutOfRange`. A `hello` or `welcome` of version 3 fails with `unsupportedProtocolVersion(3)` [criterion:WIRE-1].
- Given an arrow key or Fn that is down, then the next Space or letter from the Client has neither of the two flags. An arrow key, F11, Home and a keypad key keep their own flags [criterion:SHORTCUT-3].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| SHORTCUT-1 | `system-shortcut-table` | `Tests/InputEngineTests/SystemShortcutTests.swift` | "System actions inject key events from the shortcut table" |
| SHORTCUT-1 | `system-shortcut-cg-flags` | `Tests/InputEngineTests/SystemShortcutTests.swift` | "CGEventInjector keeps intrinsic flags for gesture shortcuts" |
| SHORTCUT-2 | `system-shortcut-new-actions` | `Tests/InputEngineTests/SystemShortcutTests.swift` | "App Expose, Show Desktop, and Apps inject through the gate" |
| SHORTCUT-3 | `system-shortcut-own-flags` | `Tests/InputEngineTests/SystemShortcutTests.swift` | "A key takes the Fn and keypad flags only from itself" |
| SWIPE-1 | `swipe-restarts-on-finger-change` | `apps/ClientAppleTests/TrackpadSwipeTests.swift` | "Pending swipe restarts from the new centroid on finger change" |
| SWIPE-1 | `swipe-staggered-landing` | `apps/ClientAppleTests/TrackpadSwipeTests.swift` | "Staggered finger landing promotes to swipe and cancels scroll" |
| SWIPE-2 | `swipe-maps-each-direction` | `apps/ClientAppleTests/TrackpadSwipeTests.swift` | "Three- and four-finger swipes map each direction to one action" |
| WIRE-1 | `wire-media-system-actions-v6` | `Tests/CoreProtocolTests/MessageCodecLawTests.swift` | "All 16 SystemAction values round-trip at v6 and 0 or 17 fail" |
| WIRE-1 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |

## Formal model

- `formal/HostInputSafety.tla` models the Host input gate across active Session state, view-only, forced view-only, and Accessibility trust.
- `NoInjectionWhenBlocked` holds: no input action injects when the Session is inactive, view-only, forced view-only, or untrusted.
- `NoStuckInputsWhenInactiveOrViewOnly` and `ForcedViewOnlyDisablesInput` hold across disconnect, revocation, stop hosting, and Accessibility loss.
- The model has no touch centroids, swipe directions, or `SystemAction` raw values. The Client swipe tests, CoreProtocol codec tests, and InputEngine shortcut tests cover them.
