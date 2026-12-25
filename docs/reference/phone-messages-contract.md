# Phone Messages Contract

This document gives the one rule for all messages of the phone (`#246`). `MessagePlan` gets the set of open messages. It says what shows, what stays in reach below it and what waits.
The contracts of the approvals, of Ask, of a followed window and of the prompts say what each message is. This contract says when it shows.

## Order

The first open message of this list shows:

1. An approval that asks
2. A step for the finger
3. A question of a followed window
4. An approval that waits for the Mac
5. A notice about the display
6. Ask that looks at the screen
7. The result of an unlock
8. Unlock
9. A reason why the Mac takes no input
10. A prompt of macOS
11. An open password field
12. The result of an approval
13. The end of Ask
14. The end of a followed window
15. The notices of the menus, the files, the dictation, the clipboard, the power and the update
16. A followed window that works
17. The guide

The first screen has its own card for a lost connection, and that card speaks. So the list has no message for it.

## Rules

- A message that needs an answer comes before each result. A result never covers a question.
- Unlock, the result of an unlock and Stop of a running Ask always stay in reach. When another message shows, they stand below it.
- The end of Ask stands below a question. In each other case it waits.
- A message that waits is not lost. It shows after the messages before it are gone.
- When the messages need more height than the picture has, they scroll.
- With App Lock closed, no message shows.
- `WorkspaceStore.openMessages` is the only place that decides which messages are open. `WorkspaceMessageView` draws one message, and it has no rule about another one.

## Places

- The picture and the first screen show each message.
- A page of Vetro and This Mac show the approvals, a question and the end of a followed window at the bottom edge. No row of the page moves.
- A panel shows an approval at its bottom edge, so no answer moves. The panel with the text for Ask shows it at the top, because the keyboard is at the bottom.
- A page does not show the other messages. They show again after the page closes.

## Touches

- When the shown messages change, the old and the new place of the messages rest for 0.7 seconds. A touch there sends nothing and presses nothing.
- The same holds for a panel, and for a page of Vetro.
- When an approval arrives or goes away over an open question, the answers of that question also rest again. The same holds for the choices of Ask.
- A message that only gets another height gives back the free part after 0.7 seconds.

## VoiceOver

- `MessageVoice` speaks each new message one time, when it shows. A message that waited is spoken when its turn comes.
- A message that closed and comes back is new.
- The text of a running dictation and the guide are not spoken here.

## Limits

- The rule holds inside Vetro. A sheet of iOS can cover a message.
- VoiceOver presses a button directly, also in the 0.7 seconds. The focus of VoiceOver stays on its element, so no other button gets the press.

## Acceptance criteria

- Given two open messages, then the list above decides which one shows [criterion:MESSAGE-1].
- Given a question, then no result shows in its place, and Unlock and Stop are in reach with each message [criterion:MESSAGE-2].
- Given a change of the messages, then the place under the finger rests for 0.7 seconds [criterion:MESSAGE-3].
- Given a new message, then VoiceOver speaks it one time, when it shows [criterion:MESSAGE-4].
- Given a page or a panel, then its messages move no row and no answer [criterion:MESSAGE-5].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MESSAGE-1 | `message-pairs` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-2 | `message-rules`, `client-message-old-result`, `client-message-unlock` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-3 | `client-message-panel-rest` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-3 | `client-touch-rest`, `client-touch-rest-place` | `apps/ClientAppleTests/TouchRestTests.swift` |
| MESSAGE-4 | `message-voice`, `client-message-ask-voice` | `apps/ClientAppleTests/MessagePlanTests.swift` |
| MESSAGE-5 | `message-places` | `apps/ClientAppleTests/MessagePlanTests.swift` |
