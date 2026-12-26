# B20/S4 Controls for the Hand Contract

This document gives the rules for the pointer speed, the controls for the left hand, the drag lock and the key sounds (`#254`, `#166`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decisions.

## Tracking Speed

- `TrackingSpeed` has 7 steps. Step 4 is the speed of today. One step changes the speed by 30 percent.
- The step changes the pointer on the trackpad and on the picture in Pointer. Scrolling, a mouse, a Pencil and direct touches do not change.
- A card holds the slider. It sits at the top of the trackpad, or at the top of the picture when no trackpad shows. The trackpad stays in use, so the person feels each step at once.
- This Mac opens the card. Commands finds it by its name.
- Mac Details and Settings are tiles in the same grid. When the panel is higher than the screen, each tile scrolls above the End Session bar.
- The card is not a sheet. It hides the practice card, a banner at the same place and the keyboard button until the person taps Done. A search result that opens a keyboard closes the card.

## Left-Handed Controls

- One switch in Settings moves the V button, its tools, the keyboard button and the microphone to the other side.
- On the block of keys and on the joined keys, Space and the microphone exchange their places. On the two halves, the microphone goes to the right half and the slash key to the left half.
- The set of keys and the width of each row stay the same.

## Drag lock

- One finger rests on the trackpad, or on the picture in Pointer. After 0.32 seconds the old drag cue comes. After 0.7 seconds the drag locks.
- A lock sends nothing. The first slide presses the button at the place of the pointer and then moves it.
- The finger can lift and slide again as often as needed. One tap releases the button and gives no click.
- A tap before the first slide ends the lock, and the Mac gets nothing.
- A second finger before the first slide ends the lock and does its usual work. During the drag, a second finger does nothing.
- Space takes over the held button. The item then drops when Space goes up.
- In Touch, a finger on the picture drops the item and does nothing else. A mouse click drops it first and then clicks.
- With `Draw With Pencil` or `Simulator Fingers`, a tap on the picture drops the item. A stroke or a pinch does nothing, and a message says why.
- A Pencil that is only near the picture does not move the item.
- No tool ends the lock by itself. The trigger of a controller, a double tap on the Pencil, `Use Controller` and the badge of a mode give the same message.
- A new model, a new view, a sheet, App Lock and the background each give one release. View Only, a cancelled touch and the end of the Session do the same.
- For a new display or window, the Host releases the button. The phone then sends nothing.
- A Mac that refuses input starts no hold and no lock, on the trackpad and on the picture. A block during a drag ends the lock.
- A front app that Vetro cannot control is not such a block (`blockOfThePointer`). The hold, the lock and a locked item stay.
- A release goes out also when no picture shows. The Host ignores a release for a button that is not down.
- The keyboard, the open tools and typed letters keep the lock. A swap of the keyboard and the hide key of an iPad also keep it.
- The automatic keyboard and a new size of the Vetro Display wait until the item drops. The view for a mouse or a hardware keyboard that connects or goes away waits too.
- A menu command in the bar does not run while the drag holds an item, because the Host first releases each held button. The phone sends nothing and says to drop the item first.
- The pointer shows a filled disc. A label at the pointer gives the next step while no finger is down.
- VoiceOver has one action on the surface, Lock Drag or Drop. With `Draw With Pencil` or `Simulator Fingers`, the picture does not have it.

## Lost connection

- `held-input-contract.md` holds the rule for each held input, also for a locked drag.
- When the connection stops for 2 seconds, the Host releases the button. The phone ends the lock and releases each held button.
- A mouse button that the person still holds then does nothing. It goes down again only at the next press.
- A lift never waits for the answer to a ping, also when the connection to the phone is full. The Host sends one answer at a time, and only the newest one waits. So a phone that reads nothing cannot fill the memory of the Mac.

## Key sounds

- `KeyFeedback` has 3 choices: Off, System Click and Mechanical. System Click is the first choice.
- Each typed key, each repeat, each modifier at the touch, fn and a pressed Click key give one sound and one light tap.
- A release, a cancelled touch, a finger that slides off and the microphone key give nothing.
- The phone sends the key first. The sound comes in the next step of the main thread.
- The sounds are system sounds, so the silent switch stops them, and they do not touch the audio of the Mac.
- `scripts/make-key-sounds.py` makes the two sounds of Mechanical. They are own work, and the license notices name them.

## Limits

- A person must feel how often a resting finger locks by accident. The value to change first is 0.7 seconds.
- One display shows on the phone, so a drag from display to display is not possible.
- iOS draws the microphone of its own keyboard, so the switch cannot move it.
- Apple does not document the numbers of the system key sounds.
- iOS gives no public value for its own keyboard sounds setting, so System Click also sounds for a person who turned them off.

## Acceptance criteria

- Given Tracking Speed, then the person sets 7 steps, and each step acts inside the same stroke [criterion:HAND-SPEED-1].
- Given Left-Handed Controls, then the V button and the microphone change sides in each form [criterion:HAND-LEFT-1].
- Given a long hold that locks a drag, then the finger can lift and continue, and 1 tap drops the item [criterion:HAND-LOCK-1].
- Given a locked drag that ends in a different way, then the Mac gets exactly 1 release [criterion:HAND-LOCK-2].
- Given a locked drag and a connection that stops, then both sides end the drag after 2 seconds [criterion:HAND-LOST-1].
- Given Mechanical, then the key goes out before its sound, and each key gives 1 sound [criterion:KEY-SOUND-1].
- Given Off or a refused key, then 0 sounds and 0 taps play [criterion:KEY-SOUND-2].
- Given key sounds, then the audio session of the Mac sound does not change [criterion:KEY-SOUND-3].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| HAND-SPEED-1 | `tracking-speed-steps`, `tracking-speed-live`, `tracking-speed-saved`, `tracking-speed-card-place`, `tracking-speed-card-input` | `apps/ClientAppleTests/TrackingSpeedTests.swift` |
| HAND-SPEED-1 | `search-closes-speed-card` | `apps/ClientAppleTests/FunctionSearchKeyboardTests.swift` |
| HAND-LEFT-1 | `left-hand-mirror`, `left-hand-list`, `left-hand-microphone`, `left-hand-composition`, `left-hand-saved` | `apps/ClientAppleTests/LeftHandedControlsTests.swift` |
| HAND-LOCK-1 | `drag-lock-starts`, `drag-lock-continues`, `drag-lock-drops`, `drag-lock-unused`, `drag-lock-second-finger`, `drag-lock-second-finger-later`, `drag-lock-space`, `drag-lock-label-place` | `apps/ClientAppleTests/DragLockTests.swift` |
| HAND-LOCK-1 | `drag-lock-keyboard-stays`, `drag-lock-assistive`, `drag-lock-refused`, `drag-lock-front-app` | `apps/ClientAppleTests/DragLockSessionTests.swift` |
| HAND-LOCK-1 | `drag-lock-keyboard-swap` | `apps/ClientAppleTests/PhoneKeyboardInputTests+Compositions.swift` |
| HAND-LOCK-2 | `drag-lock-release` | `apps/ClientAppleTests/DragLockTests.swift` |
| HAND-LOCK-2 | `drag-lock-session-end`, `drag-lock-picture-touch`, `drag-lock-mouse`, `drag-lock-new-session`, `drag-lock-block`, `drag-lock-no-picture`, `drag-lock-new-surface` | `apps/ClientAppleTests/DragLockSessionTests.swift` |
| HAND-LOST-1 | `held-button-ping`, `drag-lock-silent-mac`, `mouse-button-silent-mac`, `drag-lock-let-go` | `apps/ClientAppleTests/DragLockSessionTests.swift` |
| HAND-LOST-1 | `host-lift-before-pong`, `host-pong-newest` | `apps/HostMacTests/HostHeldButtonTests.swift` |
| HAND-LOCK-2 | `host-release-once` | `Tests/InputEngineTests/ExtraReleaseTests.swift` |
| HAND-LOCK-2 | `drag-lock-tool-tap`, `drag-lock-tool-stroke`, `drag-lock-beside-finger`, `drag-lock-tool-change`, `drag-lock-controller`, `drag-lock-controller-gone`, `drag-lock-places`, `drag-lock-old-trigger`, `drag-lock-pencil-near`, `drag-lock-hardware` | `apps/ClientAppleTests/DragLockSessionTests+Tools.swift` |
| KEY-SOUND-1 | `key-feedback-order`, `key-feedback-once`, `key-feedback-repeat`, `key-feedback-kinds`, `key-feedback-assistive`, `key-feedback-saved` | `apps/ClientAppleTests/KeyFeedbackTests.swift` |
| KEY-SOUND-2 | `key-feedback-off`, `key-feedback-blocked`, `key-feedback-slide-off` | `apps/ClientAppleTests/KeyFeedbackTests.swift` |
| KEY-SOUND-3 | `key-feedback-audio-session`, `key-sound-files` | `apps/ClientAppleTests/KeyFeedbackTests.swift` |
