# Pencil Contract

This document gives the rules of `Draw With Pencil` (`#165`). With it, an Apple Pencil on the iPad draws in a Mac app with pressure and tilt.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Stroke

- The Client sends each sample of the Pencil at once, up to 240 in one second. All samples of one touch event go in one message, 32 at most (`InputEvent` tag 22).
- The Client does not smooth the stroke and does not send predicted samples. So the ink is not later than the Predicted Cursor.
- A sample has the place, the pressure, the altitude and the azimuth. The iPad gives the pressure as an estimate first. The Client sends that value, because it cannot change ink that the Mac drew.
- A stroke starts at the first touch, with no wait and no distance. A stroke that starts beside the picture draws nothing.

## On the Mac

- The Host posts the strokes as mouse events with tablet fields. A pen comes near, presses, draws, lifts and goes away (`Sources/InputEngine/PenStroke.swift`).
- macOS drops the tablet fields when the subtype comes after them. It also prefers the older 8-bit pressure when that value is not 0. `Sources/InputEngine/PenEvents.swift` holds the order.
- The lowest pressure of a touch is 1/255, because 0 means that the pen does not touch.
- The tilt is the angle divided by 90 degrees, in each direction. The two directions of `y` are different in the text of Apple and in Mac apps. The Host follows the apps. A walk decides, and a correction needs no new Client.
- A tapped Shift key in the Client counts for the full stroke, as it does for a drag.
- In Focus Window, the Host refuses a hover and a press over a part that another window covers. A stroke that started in the window goes on.
- A held mouse button lifts before the pen presses. While the pen is down, no other pointer message moves it.

## Palm

- While the mode is on, only the Pencil sends messages from the picture and from the trackpad. Each finger and each palm sends 0, also when it lands before the Pencil.
- Two fingers still zoom the picture on the iPad, because this sends nothing to the Mac. They cannot zoom while the Pencil is near, or in the 0.5 seconds after it. A zoom that already runs stops when the Pencil comes near.
- `docs/reference/touch-owner-contract.md` has the rule for the palm on each other surface. A palm that lands on a key before the Pencil comes near still types. The mode does not close the keyboard.

## Mode

- The tile is in This Mac on an iPad, and the page closes with the tap. The choice stays on the device. An iPhone has no tile, and the search gives the reason.
- A Pencil that touches the picture with the mode off gets one offer: "Draw with pressure and tilt?" Draw turns the mode on. The touch still counts as a click. The offer shows one time in a Session, and no more after the first use of the mode. It does not show with an older Mac, in View-Only, during a block, in the `Gamepad` form or during the practice.
- The app has no sentence about the double tap, because iOS does not say which Pencil is there.
- A double tap on the Pencil changes the mode, but not during a stroke, not during a locked drag and not in the `Gamepad` form. The Client does nothing when the person set the double tap to off or to a shortcut.
- A blue badge shows the mode, with the same rules as `docs/reference/simulator-fingers-contract.md`.
- With the mode off, the Pencil is a finger. Before this change, iPadOS sent one old hover place at the end of a drag, and the pointer jumped to it. The Client now ignores a hover while the Pencil touches.

## End

- The pen goes away 100 ms after the last touch or hover.
- Each end lifts the pen one time and takes it away. The ends are View-Only, a sheet, a lock, Secure Input, another picture, the badge and the end of the Session.
- After an end in the middle of a stroke, the rest of that stroke draws nothing.

## Acceptance criteria

- Given a stroke, then the Mac app reads the path, the pressure and the tilt of each sample in order [criterion:PEN-STROKE-1].
- Given a palm on the picture or on the trackpad, then the Host gets 0 messages from it [criterion:PEN-PALM-1].
- Given the mode off, then the Pencil is a finger. Given a double tap, then the mode changes [criterion:PEN-MODE-1].
- Given a Pencil on the picture with the mode off, then 1 offer shows in the Session. A tap on Draw starts the mode [criterion:PEN-OFFER-1].
- Given View-Only, then the Host posts 0 events. Given each end, then no pen stays near or down [criterion:PEN-END-1].
- Given the messages, then each one keeps its bytes, its limit and bit 35 [criterion:PEN-WIRE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PEN-STROKE-1 | `pencil-stroke-order`, `pencil-event`, `pencil-tilt`, `pencil-clicks`, `pencil-window`, `pencil-alone`, `pencil-covered` | `Tests/InputEngineTests/PencilStrokeTests.swift` |
| PEN-STROKE-1 | `pencil-engine-stroke`, `pencil-engine-long` | `apps/ClientAppleTests/PencilStrokeEngineTests.swift` |
| PEN-STROKE-1 | `client-pencil-stroke`, `client-pencil-hover`, `client-pencil-beside` | `apps/ClientAppleTests/PencilTests.swift` |
| PEN-STROKE-1 | `client-pencil-other-message`, `client-pencil-typing` | `apps/ClientAppleTests/PencilTests+Hand.swift` |
| PEN-PALM-1 | `client-pencil-palm` | `apps/ClientAppleTests/PencilTests.swift` |
| PEN-PALM-1 | `client-pencil-other-hand`, `client-pencil-old-finger`, `client-pencil-zoom` | `apps/ClientAppleTests/PencilTests+Hand.swift` |
| PEN-MODE-1 | `client-pencil-off`, `client-pencil-tap` | `apps/ClientAppleTests/PencilTests.swift` |
| PEN-OFFER-1 | `client-pencil-offer`, `client-pencil-offer-quiet` | `apps/ClientAppleTests/PencilTests+Hand.swift` |
| PEN-OFFER-1 | `client-message-pencil` | `apps/ClientAppleTests/DeviceMessageTests.swift` |
| PEN-END-1 | `pencil-gate`, `pencil-laws` | `Tests/InputEngineTests/PencilStrokeTests.swift` |
| PEN-END-1 | `pencil-engine-cancel` | `apps/ClientAppleTests/PencilStrokeEngineTests.swift` |
| PEN-END-1 | `client-pencil-release` | `apps/ClientAppleTests/PencilTests.swift` |
| PEN-WIRE-1 | `pencil-wire`, `pencil-wire-limit`, `pencil-negotiated`, `pencil-sample-range` | `Tests/CoreProtocolTests/PencilProtocolTests.swift` |

## Walk of the owner

Nobody drew with a real Apple Pencil yet. A person does these steps with an iPad and a Mac:

1. Sign a PDF in Preview. Apple names the pressure of Preview only for a Force Touch trackpad, so a line with one width can be correct there.
2. Draw in one Mac app that reads a tablet. Press softly and firmly, and tilt the Pencil to the left, to the right, to you and away from you.
3. Rest the palm on the glass first, then draw. The Mac must get no click and no scroll.
4. Compare the ink with the tip in a slow line and in a fast line, on the home network.
5. Lock the iPad in the middle of a stroke. The line must end there.
