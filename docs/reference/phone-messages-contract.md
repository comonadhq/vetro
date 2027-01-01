# Phone Messages Contract

This document gives the one rule for all messages of the phone (`#246`). `MessagePlan` gets the set of open messages. It says what shows, what stays in reach below it and what waits.
The contracts of the approvals, of Ask, of a followed window and of the prompts say what each message is. This contract says when it shows.

## Order

The first open message of this list shows:

1. An approval that asks
2. A step for the finger
3. A question of a followed window
4. The question for the microphone
5. An approval that waits for the Mac
6. Ask that looks at the screen
7. The result of an unlock
8. The end of a password fill, then the question to confirm Face ID on the Mac
9. A reason why the Mac refuses the front app
10. A prompt of macOS
11. An open password field
12. A notice about the display
13. The result of Fit to iPhone
14. The result of an approval
15. The end of Ask
16. The end of a followed window
17. The notices of the menus and the files, then an open microphone, then the notices of the dictation, the clipboard, the power and the update
18. The offer to use a controller, then the offer to draw with the Pencil
19. A followed window that works
20. The last step to use the Mac away from home
21. The guide
22. The badge of `Draw With Pencil` or `Simulator Fingers`

The first screen has its own card for a lost connection, and that card speaks. So the list has no message for it.

## Rules

- A message that needs an answer comes before each result. A result never covers a question.
- The result of an unlock, Stop of a running Ask and the badge of a tool on the picture always stay in reach. The same holds for Stop of an open microphone. When another message shows, they stand below it.
- Only a question holds back a result. In each other case, the results of an approval, of Ask and of a followed window stand below the first message. The end of Ask also stands below a question.
- News has a life of 6 seconds: "Mac unlocked.", "Ready on the Mac.", a menu command that went to the Mac and a finished lock or sleep. The result of Fit to iPhone has the same life. A reason why the Mac refuses the front app, the offer to use a controller and the offer to draw have the same life. With VoiceOver, or when the message scrolls, the life is 20 seconds (`NoticeTimes`). The time runs only while the message is in view, and not behind a page.
- "Ready on the Mac." has the button Paste. It presses Command-V on the Mac one time (`WorkspaceStore.pasteOnTheMac`).
- An unlock of the Mac also ends the message "Mac locked."
- A failure, a refusal and the end of an update stay until Dismiss, because the person must read them.
- A message that waits is not lost. It shows after the messages before it are gone. A click closes a step for the finger only when the step is in view.
- When the messages need more height than their area has, they scroll. The text of two or more messages grows to the second accessibility size, so that a button of the second message stays in view.
- The panel of a blocked Mac is not a message (`b20-s1-screen-models-contract.md`). It has the button Unlock and the result of the last unlock. So a locked Mac has no message for the lock, and each other message shows beside the panel.
- With App Lock closed, no message shows.
- In the `Gamepad` form, only the hint of the form itself shows. The other hints and the practice explain the trackpad and the picture.
- `WorkspaceStore.openMessages` is the only place that decides which messages are open. `WorkspaceMessageView` draws one message, and it has no rule about another one.

## Places

- In Split, a message stands at the top of the trackpad. Else it stands at the top of the picture. `b20-s1-screen-models-contract.md` gives the place. A message comes with a short move down, and only as a fade with Reduce Motion. The first screen shows them at the bottom edge, so that no message covers its cards.
- A page of Vetro and This Mac show the approvals, a question and the end of a followed window at the bottom edge. No row of the page moves. The message has the side edges of the cards.
- This Mac has its own height. It grows by the height of a message, up to the height of the screen. Above that, the page scrolls.
- With large text, the messages can be higher than their area. Then they scroll, and their lower edge is soft while more text follows. The text in a panel for an answer does the same. The empty space below its last line does not count.
- A panel shows an approval at its bottom edge, so no answer moves. The panel with the text for Ask shows it at the top, because the keyboard is at the bottom.
- A page does not show the other messages. They show again after the page closes.

## Touches

- While the Pencil draws, a palm presses no button of a message (`touch-owner-contract.md`).
- When the shown messages change, the old and the new place of the messages rest for 0.7 seconds. A touch there sends nothing and presses nothing.
- The same holds for a panel, for the panel of a blocked Mac and for a page of Vetro.
- When an approval arrives or goes away over an open question, the answers of that question also rest again. The same holds for the choices of Ask.
- A change inside a panel that can move an answer also starts the rest. Examples are the result of an answer, a reason and a changed question.
- A message that only gets another height gives back the free part after 0.7 seconds.

## VoiceOver

- `MessageVoice` speaks each new message one time, when it shows. A message that waited is spoken when its turn comes.
- A message that closed and comes back is new. A second refusal with the same words is a new event, so VoiceOver speaks it again.
- One lost connection is one event, also when the phone tries another route. Its banner stays one view, so the focus stays on Cancel.
- A followed window that works is not spoken. After a good answer, the phone shows and speaks the question no more.
- VoiceOver speaks the words of the panel of a blocked Mac one time, and again after each new result of an unlock.
- The title of a blocked input is a complete sentence in each language. VoiceOver speaks it and the next step with one period between them.
- VoiceOver does not speak the text of a running dictation, the guide and the badge of a mode here.

## Limits

- The rule holds inside Vetro. A sheet of iOS can cover a message.
- VoiceOver presses a button directly, also in the 0.7 seconds. The focus of VoiceOver stays on its element, so no other button gets the press.

## Acceptance criteria

- Given two open messages, then the list above decides which one shows [criterion:MESSAGE-1].
- Given a question, then no result shows in its place. No other message holds back a result, and Stop is in reach. The panel of a locked Mac keeps Unlock in reach [criterion:MESSAGE-2].
- Given a change of the messages, then the place under the finger rests for 0.7 seconds [criterion:MESSAGE-3].
- Given a new message, then VoiceOver speaks it one time, when it shows [criterion:MESSAGE-4].
- Given a page or a panel, then its messages move no row and no answer. This Mac makes room for its message, and no letter shows below a message. During the practice, a message takes the place of the card, and the card returns [criterion:MESSAGE-5].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MESSAGE-1 | `message-pairs` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-2 | `message-rules`, `client-message-old-result`, `client-message-unlock`, `client-message-unlock-result`, `client-message-life`, `client-message-timer`, `client-message-old-lock`, `client-message-waiting-step`, `client-message-large-text` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-2 | `message-soft-edge` | `apps/ClientAppleTests/WorkspaceBannerLayoutTests.swift` |
| MESSAGE-2 | `client-message-microphone`, `client-message-controller`, `client-message-pencil`, `client-message-tool`, `mode-badge-small`, `mode-badge-clock` | `apps/ClientAppleTests/DeviceMessageTests.swift` |
| MESSAGE-2 | `client-menu-sent` | `apps/ClientAppleTests/ClientMenuCommandTests+Start.swift` |
| MESSAGE-3 | `client-message-panel-rest`, `client-message-panel-line` | `apps/ClientAppleTests/ClientJobTests.swift` |
| MESSAGE-3 | `client-touch-rest`, `client-touch-rest-place` | `apps/ClientAppleTests/TouchRestTests.swift` |
| MESSAGE-3 | `blocked-panel-rest` | `apps/ClientAppleTests/BlockedPanelTests.swift` |
| MESSAGE-4 | `client-block-voice` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
| MESSAGE-4 | `message-voice`, `client-message-ask-voice`, `client-message-events` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-4 | `client-message-answered` | `apps/ClientAppleTests/ClientJobTests.swift` |
| MESSAGE-5 | `message-places`, `client-message-first-screen` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-5 | `message-before-guide` | `apps/ClientAppleTests/SessionMessageTests.swift` |
| MESSAGE-5 | `mac-panel-message-room`, `mac-panel-message-edges`, `mac-panel-message-gap` | `apps/ClientAppleTests/MacPanelMessageTests.swift` |
