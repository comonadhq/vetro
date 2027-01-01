# B20/S7 Practice Contract

This document gives the rules for the practice in the first Session and for the hint of each tool (`#241`, `#262`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decision D25.

## Practice

- The first Session shows one card with one action at a time. The actions are move, click, scroll, type and drag (`FirstPractice`).
- Touch has 4 actions and no move, because a tap moves the pointer and clicks.
- The card never stops the input. A touch on its text goes to the trackpad or the picture. Only Skip takes a touch (`GuideCardView`).
- The Client reads the input that it sends (`PracticeReader`). It does not ask the Mac, so the protocol has 0 changes.
- Each way of input counts: a finger on the trackpad or the picture, Space, a mouse, the keys and dictated text.
- Only an event that leaves the phone counts. Input during a block does not count, because the Mac refuses it.
- A press with less than 0.5 percent of travel is a click. A longer one is a drag.
- An action that the person does early counts. The card then does not ask for it again.
- The first character ends the type step. An arrow, Return, Space, a modifier key or a shortcut does not.
- With no keyboard on the screen and no hardware keyboard, the type step says to pull the V button up. With VoiceOver it names Vetro Controls and Keyboard. A mouse is not a keyboard.
- VoiceOver speaks the name `Vetro Controls` for the V button, because the button has this label.
- A block of the input or App Lock hides the card. The same step returns after it.
- Skip or the last action ends the practice for all later Sessions. A person who closed the earlier gesture guide gets no practice.
- The offer to use the Mac away from home waits for the end of the practice. In a Session, its message stands before the guide card and never during the practice.
- The last card closes by itself after 6 seconds, also when the view changes. A change of the model does not start the practice again.

## Place of the card

- With a trackpad on the screen, the card is at the top of the trackpad. Else it is at the top of the picture.
- The card never covers the V button. At the largest text size, it stays in the trackpad and shows its full sentence.
- Over the picture, each other message comes first, but not the badge of a mode. The badge stands below the card (`phone-messages-contract.md`). The practice comes before a hint.

## Word on the trackpad

- The word Trackpad shows in the middle of the trackpad until the first touch there (`TrackpadWord`). It shows in three Sessions with a touch, and then never again. A Session with no touch on the trackpad does not count.
- A guide card, the card of Tracking Speed and a block of the input hide the word.

## Hints

- Each tool shows its sentence one time, at the first use after the practice (`ScreenTool.hint`). The Client saves this for all Macs.
- Pointer, Touch, Split View and Keyboard use the card. Windows and This Mac show the sentence at the top of their own sheet, also during a block.
- A card with a hint closes after 6 seconds, or at a block, App Lock or a lost connection. It does not come back. The time starts when the card is on the screen, not behind another message.
- When a person uses a second tool before the first hint shows, the first tool keeps its hint for its next use.
- Gamepad, Draw With Pencil and Simulator Fingers show the sentence of their function in the card, at the first start of the mode (`HintTopic`). In the `Gamepad` form, the card is on the picture, and no other hint and no practice shows there. The keys of the gamepad end no step of the practice.
- Commands gets no hint, because its sheet shows a sentence each time.
- A tool that the person uses during the practice shows no hint directly after it.
- A tool that is off shows no hint. A keyboard that connects by itself uses no hint.
- The end of the practice counts the tools that are on as shown.

## Practice field on the Mac

- In the first Session, the setup and Pair Device show a large text field with 30 lines or more. It takes the click, the letters, the scroll and the drag (`PairingPracticeField`). With no Session, the Mac says to finish on the phone.
- Vetro does not save the text.

## Limits

- The Mac field is on the display that shows the window of Vetro. With 2 displays, the phone can show the other one.
- An earlier version of the Mac app has no practice field. The practice still works there.
- Nobody walked the practice with a new person yet.

## Acceptance criteria

- Given the first Session, then a card covers move, click, scroll, type and drag, and 1 tap ends it [criterion:PRACTICE-1].
- Given the card, then the Mac gets the same input as without it [criterion:PRACTICE-2].
- Given an ended practice, then no later Session starts it [criterion:PRACTICE-3].
- Given the first use of a tool after the practice, then its hint shows 1 time [criterion:HINT-1].
- Given a new paired device in its first Session, then the Mac shows a text field to practice in [criterion:PRACTICE-4].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PRACTICE-1 | `practice-steps`, `practice-any-order`, `practice-each-input`, `practice-keyboard`, `practice-card-size` | `apps/ClientAppleTests/FirstPracticeTests.swift` |
| PRACTICE-2 | `practice-never-blocks-input`, `practice-touch-passes`, `practice-hidden-when-blocked` | `apps/ClientAppleTests/FirstPracticeTests.swift` |
| PRACTICE-3 | `practice-ends-once`, `practice-skip`, `practice-last-card` | `apps/ClientAppleTests/FirstPracticeTests.swift` |
| HINT-1 | `tool-hint-once`, `tool-hint-waits`, `tool-hint-sheet`, `practice-card-time` | `apps/ClientAppleTests/FirstPracticeTests.swift` |
| HINT-1 | `mode-hint-once`, `mode-hint-practice` | `apps/ClientAppleTests/MacTileTests.swift` |
| HINT-1 | `tool-hint-fading` | `apps/ClientAppleTests/FirstPracticeTests+OpenSession.swift` |
| HINT-1 | `tool-hint-reconnect`, `tool-hint-lock` | `apps/ClientAppleTests/FirstPracticeTests+OpenSession.swift` |
| PRACTICE-4 | `host-pair-practice` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |

`VoiceOverUITests` reads the card, its Skip button and the list of gestures.

## Screens

| App | Screen | State |
|---|---|---|
| Client | `workspace-practice` | The first step on the trackpad in Split. |
| Client | `workspace-practice-touch` | The first step over the picture in Touch. |
| Client | `workspace-hint` | The hint of Touch. |
| Host | `pair-device-done` | The practice field after a pairing. |

## Walk with a new person

| Step | Action | Expected |
|---|---|---|
| 1 | Pair a new phone. Give no help. | The card asks for a move, and the pointer moves. |
| 2 | Do the 5 actions in the field on the Mac. | Each action changes the card. The last card closes after 6 seconds. |
| 3 | Tap Touch, then Windows. | Each one shows its sentence one time. |
| 4 | End the Session and open it again. | No card shows. |

## Formal model

`formal/FirstPractice.tla` has the Session, the practice, a block or App Lock, a new start of the app and the hint of one tool.
