# Gamepad Contract

This document gives the rules of the `Gamepad` form (`#247`). Sticks and buttons on the phone play a Mac game. A controller that you pair with the phone works too.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Place

- The tile is in This Mac, and the page closes with the tap. The fan of tools has no Gamepad, because most people never play.
- When a controller connects during a Session, one message asks `Use this controller for the Mac?`. It has one button and shows one time in each Session. `phone-messages-contract.md` has its place and its life. During App Lock, View-Only, a locked Mac or a password field, the message waits until the Mac takes inputs again.
- In the form, the V button is in the middle of the bottom edge. It opens a short list: Leave Gamepad, Touch the Mac Picture, Gamepad Settings, Windows, This Mac and End Session (`GamepadTool`).
- Windows and This Mac open over the form. The form stays below the page and comes back when the page closes.
- No control of Vetro is between the controls of the game. Only while a person moves the controls, a bar shows Original Places and Done.

## Three layouts

A script measured three layouts on an iPhone 18 Pro on its side. The rest point of each thumb is 112 pt from the side edge.

| Layout | Covers the picture | Farthest control | Trigger | One thumb can aim and fire |
|---|---|---|---|---|
| Fixed Sticks, the triggers at the top edge | 16% | 38 mm | 38 mm | No |
| Free Thumbs | 17% | 25 mm | 21 mm | Yes |
| Drive, two pedals and a tilt | 16% | 29 mm | 8 mm | No camera |

`Free Thumbs` is the layout. `Drive` is good for one type of game, so its tilt is a switch in the same layout.

## Controls

- The controls are 2 sticks, a direction pad, A, B, X, Y, 2 triggers, 2 shoulders, Menu and Options. Letters are plain, and no color or symbol comes from a console.
- Each stick starts under the thumb. The left stick runs when the thumb goes 1.5 times past its ring, and its origin follows the thumb.
- The right stick turns the camera with the thumb. Past its ring, it goes on turning.
- A drag that starts on a button on the right also turns the camera. So one thumb aims and fires.
- A trigger has a hard break when it presses and a soft reset when it lifts. A button has a click. The steps of a walk are silent.
- Each button has a dark plate, so a person can read it on a white Mac window. It shows the key that it presses, and this name grows with the text size up to 1.4 times. The sheet has the keys of the sticks and the direction pad.

## Places

- From Split, an upright start and end of the form keep the size of a Vetro Display. From Full, the display gets the size of the picture above the controls. Its old size comes back after the form.
- On its side, the controls are on the picture. Upright, the picture is above the controls. A half-open fold has the picture on its upper half.
- A window takes the shape that gives larger controls. So no control covers the V button in a small window of an iPad (`SessionPlaces`).
- No control is in the area of a system gesture, below the tool button or on the crease.
- A person can move each control. It does not go over another control or out of the safe area.
- Moving the controls ends with the form and with each change of the front Mac app. The change also closes the sheet, so no key and no place goes to the wrong app. With a paired controller, the controls hide again.
- When the saved places do not fit a new screen size, the original places show. VoiceOver has an action for each direction of a move. It reads each control with its name and its key.

## Keys and mouse

- The Client maps the full state of all controls to keys and mouse buttons. A key stays down until the last control that uses it lifts.
- A person can choose another key for each part. Each Mac app keeps its own keys, places, speed and tilt.
- The standard keys are the usual ones of a game on a Mac: `W`, `A`, `S` and `D` walk, `Space` jumps, and the right trigger clicks.
- A turn sends only the change (`InputEvent` tag 23). The Host writes it in the delta fields of the event, and the pointer stays at its place. A game that locks the pointer reads only these fields.
- A press of a mouse button goes to the pointer. When the pointer is outside the picture, the press goes to the middle of the picture.
- The Client counts the time for a stick that a person holds. So a late message changes no angle.

## Other states

- Gamepad Settings opens also while the Mac takes no input. Move the Controls waits until the form shows again.
- While a panel for an answer is open, it covers the form and lifts everything. No button on the screen and no button of a controller presses then. Windows, This Mac, Gamepad Settings, App Lock and the end of the Session do the same.
- A part of a controller that a person holds through a panel, a page, App Lock or View-Only does nothing until its own lift. A part that goes up in that time presses again at once. A slow lift gives no press. The right stick turns the camera again only after it went back to its middle. The end of a Session forgets each held part.
- `Touch the Mac Picture` in the list of the V button hides the controls, and each finger touches the Mac as before. This is the way through the menus of a game.
- A start of the form ends `Draw With Pencil` and `Simulator Fingers`, so no finger on the picture goes to another mode.
- During a locked drag, a trigger or a button for the mouse does not press. It presses after the drop and after its own lift. When a controller connects or goes away during the drag, the controls change only with the button for the picture. Leave Gamepad and `Touch the Mac Picture` ask for the drop first.
- No keyboard and no Tracking Speed card shows in the form. A start sends an open word of the phone keyboard first. The keyboard of before comes back after the form, unless it opened by itself and its field lost the focus. Tracking Speed in This Mac ends the form, because its card needs the trackpad.
- When the Mac ends a hold, a part of a controller that is still down does nothing until its own lift. A stick must go back to its middle first.
- With a paired controller, the controls do not show. The Client reads it only in this form, so a controller with a weak stick never types in a document.
- The Home button of a controller stays with iOS. A mouse or a trackpad of the iPad still moves the Mac pointer.
- With `Tilt to Steer`, a turn of the phone moves the left stick to the left and right. The first 3 degrees do nothing, and 35 degrees are the full lock. The tilt steers only while the form is on its side, and the iPhone does not turn its screen in that time. An upright phone sends no tilt and can turn its screen.

## A phone that disappears

- When the phone goes away with a held stick or button, the Mac lifts all inputs after 2 seconds. `docs/reference/held-input-contract.md` has the rule.

## Real controller

- `GamepadReport` has the report descriptor and the 13 bytes of a report (`Sources/InputEngine/GamepadReport.swift`). Each report has the full state.
- The descriptor passes the published rules of the macOS event driver. It never sends the Home usage, because Home opens an app.
- `InputEvent` tag 24 has the full state. The Host sends it to `VirtualGamepadPort`, and each end sends a neutral report.
- The signed Host offers bit 43 when it has the virtual HID entitlement. With bits 36 and 43 on both devices, the Gamepad sheet offers `Use a Virtual Gamepad`. It starts off. Each Mac app keeps its own choice.
- With this switch on, the Client sends each change of the full state once. It sends no game keys or mouse turns. A switch back lifts the controller before the next key. A held control must return to rest after a pause.
- The Host creates the controller on the first press. It sends a neutral report before the first state. A report error closes the device. A loss of control or a Session end closes it even if Accessibility is no longer available.
- On macOS 27.3 a separate HID reader saw the controller and its neutral report. The Game Controller framework did not list it. Use keys and mouse for a game that cannot see the device.

## Limits

- Some games read the mouse below the events of macOS. They do not see a turn of the camera. Only the real controller can help there.
- The Client has no press of the right stick on the screen, no change of the size of a control and no rumble.
- Two controllers at the same time are one: the last one that connected plays.

## Acceptance criteria

- Given the Gamepad form on any screen, then each control has its own place, and a person can move it [criterion:PAD-FORM-1].
- Given a finger on a control, then the Mac gets its key, its button or its turn [criterion:PAD-KEYS-1].
- Given a paired controller, then its inputs reach the Mac in the form, and the controls hide [criterion:PAD-CONTROLLER-1].
- Given a turn, then the Mac pointer stays. Given a full state, then a game reads each input from the report [criterion:PAD-MAC-1].
- Given a lift, a lost connection, View-Only, a panel, App Lock or the end of the form, then 0 inputs stay pressed [criterion:PAD-END-1].
- Given the messages, then each one keeps its bytes, its limits and bit 36 [criterion:PAD-WIRE-1].

## Controls and tests

| Criterion | Control | Test file |
|---|---|---|
| PAD-FORM-1 | `gamepad-layout`, `gamepad-reach`, `gamepad-move`, `gamepad-hit` | `apps/ClientAppleTests/GamepadLayoutTests.swift` |
| PAD-FORM-1 | `gamepad-screens` | `apps/ClientAppleTests/GamepadPlaceTests.swift` |
| PAD-FORM-1 | `device-forms-voiceover`, `gamepad-page-returns` | `apps/ClientAppleUITests/DeviceFormsUITests.swift` |
| PAD-FORM-1 | `client-gamepad-app`, `client-gamepad-tap` | `apps/ClientAppleTests/GamepadTests.swift` |
| PAD-KEYS-1 | `client-gamepad-upright` | `apps/ClientAppleTests/GamepadTests+States.swift` |
| PAD-FORM-1 | `client-gamepad-other-app`, `client-gamepad-again`, `client-gamepad-sheet`, `client-gamepad-speed-card` | `apps/ClientAppleTests/GamepadTests+States.swift` |
| PAD-FORM-1 | `client-gamepad-sheet-block` | `apps/ClientAppleTests/ReturnToTheMacTests.swift` |
| PAD-CONTROLLER-1 | `client-gamepad-late-offer`, `client-gamepad-ended` | `apps/ClientAppleTests/GamepadTests+States.swift` |
| PAD-CONTROLLER-1 | `client-controller-reader` | `apps/ClientAppleTests/GamepadTests+Answers.swift` |
| PAD-KEYS-1 | `gamepad-left-stick`, `gamepad-right-stick`, `gamepad-aim`, `gamepad-many`, `gamepad-keys`, `gamepad-turn`, `gamepad-tilt`, `gamepad-feel`, `gamepad-key-file` | `apps/ClientAppleTests/GamepadEngineTests.swift` |
| PAD-KEYS-1 | `client-gamepad-keys`, `client-gamepad-turn` | `apps/ClientAppleTests/GamepadTests.swift` |
| PAD-CONTROLLER-1 | `client-gamepad-controller`, `client-gamepad-form`, `client-gamepad-offer` | `apps/ClientAppleTests/GamepadTests.swift` |
| PAD-MAC-1 | `game-turn`, `game-turn-event`, `game-place`, `game-gate` | `Tests/InputEngineTests/GameMouseTests.swift` |
| PAD-MAC-1 | `gamepad-report` | `Tests/InputEngineTests/GamepadReportTests.swift` |
| PAD-END-1 | `client-gamepad-covered`, `client-gamepad-after`, `client-gamepad-turn-waits`, `client-gamepad-turn-covered`, `client-gamepad-next-session` | `apps/ClientAppleTests/GamepadTests+Answers.swift` |
| PAD-END-1 | `client-gamepad-pages` | `apps/ClientAppleTests/GamepadTests+States.swift` |
| PAD-END-1 | `client-gamepad-leave` | `apps/ClientAppleTests/DragLockSessionTests+Tools.swift` |
| PAD-END-1 | `game-lift` | `Tests/InputEngineTests/GameMouseTests.swift` |
| PAD-END-1 | `gamepad-port` | `Tests/InputEngineTests/GamepadReportTests.swift` |
| PAD-END-1 | `client-gamepad-release`, `client-gamepad-fault`, `client-gamepad-shared-key` | `apps/ClientAppleTests/GamepadTests.swift` |
| PAD-WIRE-1 | `gamepad-wire`, `gamepad-wire-limit`, `gamepad-stick`, `gamepad-negotiated` | `Tests/CoreProtocolTests/GamepadProtocolTests.swift` |

## Walk of the owner

Nobody played a game yet. A person does these steps with an iPhone, a Mac and a paired controller:

1. Play one game that locks the pointer, in a window and on the full screen. Walk, turn, aim and fire at the same time.
2. Play one game that uses the arrow keys, and one game of another maker. Change two keys in the sheet.
3. Hold the left stick and lock the phone. The figure in the game must stop.
4. Pair a controller with the phone and play the same game. Press Menu, and look at the reaction of iOS.
5. Turn on `Tilt to Steer` on both sides of the phone. Right must go to the right.
6. Measure the time from the finger to the Mac on the home network. The goal is 20 ms or less at p95.
