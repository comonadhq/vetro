# Mouse Buttons Contract

This document gives the rules for a real mouse on the iPad and the iPhone (`#164`): the two side buttons and moves with no button.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Buttons

- `MouseButton.back` is button 4 of the mouse, and `MouseButton.forward` is button 5. They use tag 2 of `InputEvent` with the bytes 3 and 4 (`Sources/CoreProtocol/InputEvent.swift`).
- Feature bit 33 (`mouseSideButtons`) says that a Host knows the two bytes. The Client drops a side button when the Host does not offer the bit. It shows no error, because the other buttons still work.
- The Host ends a Session that sends a side button without the bit. `SessionStateMachine` holds this rule for each `InputEvent` that needs a bit (`Sources/CoreProtocol/InputEvent+Features.swift`).
- A Mac app reads the numbers 3 and 4 in `NSEvent.buttonNumber`, as from a mouse on the Mac. The app decides what they do.
- A mouse can have more buttons. The Client ignores each button after the fifth one. Before this change, such a button was a left click.
- A held side button and a move make a drag of that button. When more than one button is down, the drag belongs to the first one in this order: left, right, middle, back, forward.

## Moves

- A move with no button goes to the Mac as `pointerMove`. The Host posts it as `mouseMoved`, so menus, tooltips and hover states react.
- The Predicted Cursor moves first, in the same call. The message to the Mac follows it.

## Arrow

- While the arrow of the Client shows, the pointer of iPadOS goes away over the picture. Beside the picture it comes back. In Touch with Full, the Client draws no arrow, so the pointer of iPadOS stays.

## Gate

- Each move and each button passes the gate of a key press. The gate reads View-Only, a lock, Secure Input, the surface revision and the end of the Session.
- Each end releases the side buttons, as it releases the three other buttons.

## Acceptance criteria

- Given a mouse with side buttons, then a Mac app reads button 4 and button 5, and an unknown button does nothing [criterion:MOUSE-SIDE-1].
- Given a move with no button, then the Predicted Cursor moves first, and the Mac gets one hover move [criterion:MOUSE-HOVER-1].
- Given the arrow of the Client, then no second pointer of the device shows over the picture [criterion:MOUSE-ARROW-1].
- Given View-Only, then the Mac gets 0 moves and 0 buttons. Given each end, then 0 side buttons stay down [criterion:MOUSE-GATE-1].
- Given an older Host, then it gets only the three known buttons, and the Client shows no error [criterion:MOUSE-OLD-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MOUSE-SIDE-1 | `mouse-side-wire` | `Tests/CoreProtocolTests/MouseSideButtonTests.swift` |
| MOUSE-SIDE-1 | `mouse-side-event` | `Tests/InputEngineTests/MouseSideButtonInjectionTests.swift` |
| MOUSE-SIDE-1 | `client-mouse-mask`, `client-mouse-side` | `apps/ClientAppleTests/MouseButtonTests.swift` |
| MOUSE-HOVER-1 | `mouse-hover-move` | `Tests/InputEngineTests/MouseSideButtonInjectionTests.swift` |
| MOUSE-HOVER-1 | `client-mouse-hover` | `apps/ClientAppleTests/MouseButtonTests.swift` |
| MOUSE-ARROW-1 | `client-one-pointer` | `apps/ClientAppleTests/MouseButtonTests.swift` |
| MOUSE-GATE-1 | `mouse-side-gate` | `Tests/InputEngineTests/MouseSideButtonInjectionTests.swift` |
| MOUSE-OLD-1 | `mouse-side-negotiated` | `Tests/CoreProtocolTests/MouseSideButtonTests.swift` |
| MOUSE-OLD-1 | `client-mouse-older` | `apps/ClientAppleTests/MouseButtonTests.swift` |

## Limits

- Nobody used a real mouse with side buttons on an iPad yet. iPadOS can give a side button to its own functions in Settings, Accessibility, Touch, AssistiveTouch.
- Nobody measured which Mac browsers and file windows go back with button 4. A person must do this walk on a Mac.
