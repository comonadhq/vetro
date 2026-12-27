# B20/S4 Keyboard Gesture Contract

This document gives the rules for the gestures that show and hide the keyboard (`#289`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decisions. `docs/reference/b20-s4-typing-contract.md` holds the two keyboards.

## Each cause sets the keyboard

- `WorkspaceStore.showKeyboard(_:)` shows or hides the last used keyboard. It does nothing when the keyboard already has that form. So two causes at one moment never undo each other.
- A gesture counts as a choice of the person. The phone saves it for this Mac, and the automatic keyboard respects it.
- An open composition goes to the Mac before the keyboard hides.

## Rest of two thumbs

- `ThumbRestEngine` decides from the landings, the moves and the time. It sends nothing, and it holds back no touch (`apps/ClientApple/Input/ThumbRestEngine.swift`).
- It works on each screen where the Mac keys have two halves, for both keyboards. The thumbs rest on the picture or on the trackpad.
- One thumb lands in the left 42 percent of the width, and one lands in the right 42 percent. They are at least 45 percent of the width apart.
- The outer 20 points at each side do not count, because a hand that only holds the device rests there.
- The second thumb lands within 300 ms. Both then stay within 10 points for 300 ms.
- After 75 ms, a ring closes around each thumb. At the end, the keyboard changes, and an iPhone gives one light tap.
- The form at the landing decides the direction. With no keyboard, the rest shows it. With a keyboard, the rest hides it.
- A thumb on a key never counts. So the rest that hides the keys is above them.
- While the thumbs are still down, a move of 18 points takes the change back. The setup and the saved choice return, and the automatic keyboard follows the field of that moment. The move is then a scroll or a zoom.
- A tap of both thumbs stays a right click. After a complete rest, the Mac gets nothing until the change goes back or both thumbs lift.
- A pinch that starts during the rest stops it. A pinch that starts after the rest takes the change back at once.
- The trackpad of an iPad can move below resting thumbs. Its touches count from the place where they landed, so the Mac gets no scroll.
- In Touch, one thumb on the picture and one on the trackpad do not make a pair, because two different engines own them.
- The rest is off with VoiceOver, the Apple Pencil near the screen, a locked drag and each held button or key. It is also off with open tools, behind a sheet and while the Mac refuses input.
- `Draw With Pencil`, `Simulator Fingers` and `Gamepad` also turn it off, because two fingers have another meaning there.

## Pull on the V button

- A pull up on the V button brings the keyboard. The keys follow the thumb, and the button fades (`KeyboardPull`).
- The pull starts after 8 points, and it must be more upright than sideways. A shorter touch is a tap and opens the tools. A sideways pull does nothing.
- The lift decides. The keyboard stays after 28 percent of the way, or after a flick of 500 points per second. A pull back, or a flick back, cancels it.
- The automatic keyboard waits until the pull ends. A touch on keys that still follow the thumb does nothing, also below them.
- In the `Gamepad` form, a pull does nothing, so a thumb cannot end a game by accident. The Keyboard tool still ends the form.
- A palm beside a Pencil pulls nothing. `touch-owner-contract.md` has the rule.
- iOS moves its own keyboard, so only the row of Mac keys follows the thumb. The phone keyboard comes after the lift.
- iOS tells the height of its keyboard only when it opens. Before the first time, the layout uses a likely height for the device.

## Handle

- A white arrow down is the handle of the keyboard. It sits above each half, above the block, and above the key row of the phone keyboard. Its area is 120 by 30 points.
- A flat bar only resizes the Mac picture. So the two handles have different forms where they are near each other, for example on an iPad on its side.
- The arrow has a dark edge, so it shows on a white window too.
- A pull down or a tap on it hides the keyboard. The keyboard owns this touch, so the Mac gets nothing.
- Each handle stands free of the other parts (`SessionPlaces`). It goes away while a composition or the tracking speed card needs its place. On a screen with no other place for a message, there is no handle.
- No gesture starts on a key.

## Motion

- The V button fades out and comes back at its new place. It does not fly away from the thumb.
- With Reduce Motion, the keys do not slide. They fade, and each ring shows complete at once.

## Learning it

- The gesture list has a group with the three gestures. The practice on a screen with no keyboard says to pull the V button up.
- VoiceOver has the action Show Keyboard or Hide Keyboard on the picture and on the trackpad. The handle is a button with the name Hide Keyboard. VoiceOver says the new state.

## Limits

- The numbers for the distance of two thumbs and for a hand that holds an iPad need a test with people. Nobody measured them on a device yet.
- A test tool cannot rest two fingers in a real app. The tests send the touches to the views.
- The gamepad and Simulator Fingers come with other changes. `canRestThumbs` is the place that turns the rest off for them.

## Acceptance criteria

- Given each device with two key halves, when both thumbs rest at the two sides, then the keyboard shows or hides. The Mac gets 0 events [criterion:KEY-REST-1].
- Given a tap, a scroll, a pinch or a third finger, then the keyboard does not change. A late thumb and a hand that holds the device change nothing [criterion:KEY-REST-2].
- Given a busy hand, a tool on the picture, the gamepad or a Mac that refuses input, then the rest does nothing. A sheet and open tools stop it too [criterion:KEY-REST-3].
- Given a move after the rest, then the setup from before returns [criterion:KEY-REST-4].
- Given a pull up on the V button, then the keys follow the thumb and take no touch, and the lift decides. A tap opens the tools [criterion:KEY-PULL-1].
- Given an open keyboard in each layout, then a pull or a tap on its handle hides it, and no key types. The handle is an arrow, and the bar that resizes the picture is not [criterion:KEY-PULL-2].
- Given an assistive tool, then the picture and the trackpad have one action for the keyboard [criterion:KEY-ASSIST-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| KEY-REST-1 | `thumb-rest-counts` | `apps/ClientAppleTests/ThumbRestEngineTests.swift` |
| KEY-REST-1 | `thumb-rest-session`, `thumb-rest-sets`, `thumb-rest-quiet` | `apps/ClientAppleTests/ThumbRestSessionTests.swift` |
| KEY-REST-2 | `thumb-rest-other-touches`, `thumb-rest-stops`, `thumb-rest-moving-thumb`, `thumb-rest-two-surfaces`, `thumb-rest-busy-landing`, `thumb-rest-other-gesture`, `thumb-rest-next` | `apps/ClientAppleTests/ThumbRestEngineTests.swift` |
| KEY-REST-2 | `thumb-rest-right-click`, `thumb-rest-pinch` | `apps/ClientAppleTests/ThumbRestSessionTests.swift` |
| KEY-REST-3 | `thumb-rest-off`, `thumb-rest-tools` | `apps/ClientAppleTests/ThumbRestSessionTests.swift` |
| KEY-REST-4 | `thumb-rest-take-back` | `apps/ClientAppleTests/ThumbRestEngineTests.swift` |
| KEY-REST-4 | `thumb-rest-undo`, `thumb-rest-scroll`, `thumb-rest-automatic`, `thumb-rest-new-field` | `apps/ClientAppleTests/ThumbRestSessionTests.swift` |
| KEY-PULL-1 | `keyboard-pull-follows`, `keyboard-pull-lift`, `keyboard-pull-upright`, `keyboard-pull-no-touch` | `apps/ClientAppleTests/KeyboardPullTests.swift` |
| KEY-PULL-1 | `keyboard-gesture-pulls` | `apps/ClientAppleUITests/KeyboardGestureUITests.swift` |
| KEY-PULL-2 | `session-places-handles` | `apps/ClientAppleTests/SessionPlacesTests.swift` |
| KEY-PULL-2 | `keyboard-handle-form`, `keyboard-handle-contrast` | `apps/ClientAppleTests/KeyboardHandleTests.swift` |
| KEY-ASSIST-1 | `keyboard-action` | `apps/ClientAppleTests/ThumbRestSessionTests.swift` |
