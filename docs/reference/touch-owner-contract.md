# Touch Owner Contract

This document gives the one rule for each touch on the phone (`#163`, `#165`, `#247`). `TouchOwners` holds the rule. The picture, the trackpad, the keyboard, the Shortcut Bar and the gamepad ask it.

## Rule

- The Client decides the owner of a touch at its start, and this owner stays until the lift. The owners are the picture, the trackpad, the keys, Simulator Fingers, the Pencil and the gamepad.
- An owner gets each move, the lift and the cancel of its touch. No other surface and no other mode can take the touch in the middle.
- A touch that gets no owner at its start does nothing until its lift.
- When a surface goes away with a touch on it, for example at a turn of the phone, the Client lifts everything one time.
- When a tool starts or ends, the Client lifts everything on the Mac. A touch that is still down then has no owner.
- A locked drag is a hold of the trackpad with no touch. A tap of the Pencil or of Simulator Fingers on the picture only drops the item. Each other touch of them does nothing. `docs/reference/b20-s4-hand-contract.md` has the rule for the controller and for the start of a tool.

## Pairs

The first column has the touch that is down. A row names each owner that can start beside it.

| Is down | Can start |
|---|---|
| Picture | Picture, trackpad, keys |
| Trackpad | Picture, trackpad, keys |
| Keys | Each owner |
| Simulator Fingers | Simulator Fingers, keys |
| Pencil | Pencil |
| Gamepad | Gamepad, keys |

## Left button

- The first hand that presses owns the left button of the Mac. The hands are the trackpad with Space, the picture, a tool on the picture, a mouse and a controller (`ButtonHolder`).
- A second hand that presses sends nothing. Its button does nothing until its own lift, also when the first hand lifts earlier.
- So the Mac gets one press and one release, and no hand lifts the button of another one.
- While a hand holds the button, no drag locks. A drag that is only ready to lock ends when another hand presses.
- When the Mac ends a hold, no hand holds the button any more. A finger that stays after a pinch in the Simulator does not hold it.
- A mouse button goes up when its own surface goes away, for example when Full takes the trackpad away.
- The rule also holds for a Pencil that works as a finger, and for an older Mac.
- A mouse and a controller follow the same rule for each other button that both have.
- The tap that drops a locked item is not a press. `docs/reference/b20-s4-hand-contract.md` has the rule for it.

## Tools

- Only one of `Draw With Pencil`, `Simulator Fingers` and `Gamepad` is on at a time. A start of one ends the other one with a release.
- The device keeps one choice for `Draw With Pencil` and `Simulator Fingers`. A start of `Gamepad` clears it.
- A double tap on the Pencil does nothing in the `Gamepad` form.

## Palm

- With `Draw With Pencil` on, no finger and no palm starts anything while the Pencil is near or down, or in the 0.5 seconds after it. This holds for the picture, the trackpad, the keys, the Shortcut Bar and the divider. It also holds for the V button, the keyboard button, the handle of the keyboard and the card of Tracking Speed. A palm also presses no button of a message, and it closes no message.
- The Pencil counts on the picture, on the trackpad and on the keyboard, for a touch and for a hover.
- When the Pencil and a palm land in one event, the Pencil starts first.
- A palm that is down on the Shortcut Bar still runs nothing when it lifts later. A tap of the Pencil runs its shortcut at once, also beside a palm.
- VoiceOver presses a button with no touch, so the rule does not stop it.
- With the mode off, the Pencil is a finger, and this part of the rule does not hold.

## Acceptance criteria

- Given two touches, then the pair decides if the second one starts, and the first one keeps its owner [criterion:OWNER-1].
- Given one tool that starts, then the other tools end with a release [criterion:OWNER-2].
- Given the Pencil near or down, then no finger and no palm starts anything on a surface [criterion:OWNER-3].
- Given a lift, then no record of the touch stays [criterion:OWNER-4].
- Given a hand that holds the left button, then no other hand presses it or lifts it [criterion:OWNER-5].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| OWNER-1 | `touch-pairs`, `touch-laws` | `apps/ClientAppleTests/TouchOwnersTests.swift` |
| OWNER-1 | `client-touch-thumb` | `apps/ClientAppleTests/TouchRuleTests.swift` |
| OWNER-2 | `client-touch-tools` | `apps/ClientAppleTests/TouchRuleTests.swift` |
| OWNER-3 | `touch-palm` | `apps/ClientAppleTests/TouchOwnersTests.swift` |
| OWNER-3 | `client-touch-palm`, `client-touch-bar`, `client-touch-event` | `apps/ClientAppleTests/TouchRuleTests.swift` |
| OWNER-3 | `client-touch-cards` | `apps/ClientAppleTests/PalmOnControlsTests.swift` |
| OWNER-4 | `client-touch-records`, `client-touch-gone` | `apps/ClientAppleTests/TouchRuleTests.swift` |
| OWNER-5 | `client-button-first`, `client-button-ready`, `client-button-two-fingers`, `client-button-forgotten`, `client-button-finished-finger`, `client-button-gone`, `client-touch-old-revision` | `apps/ClientAppleTests/HeldButtonOwnerTests.swift` |
