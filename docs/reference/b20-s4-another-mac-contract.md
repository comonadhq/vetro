# B20/S4 Another Mac Contract

This document gives the rules for the change to another Mac inside a Session (`#159`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decision.

## The list

- This Mac shows Switch Mac at the top, when a person paired two Macs or more (`MacChoiceList`).
- One closed row shows at first, with the names of the other Macs. A tap opens the list in place. A search for Switch Mac opens the page with the open list.
- The Device Groups come first in the order of their names. Macs with no group come last.
- Two Macs with the same name also show their addresses.
- Each row has the name, one route or reason, and one state. The first rule that fits wins (`MacChoice`):

| Rule | Detail | State | A person can choose it |
|---|---|---|---|
| The Mac of this Session | How it is connected, for example Connected on this network | Connected, with a check mark | No |
| It refused this device | It refused the connection | Refused | No |
| This network shows the Mac, and the phone does not use cellular | Wi-Fi | Ready | Yes |
| Its tailnet route answers | Tailscale | Ready | Yes |
| The phone knows that it sleeps | It went to sleep | Asleep | No |
| Its last check asked for a Cloudflare sign-in | It needs a Cloudflare sign-in | Sign in | No |
| It has a saved Cloudflare address | Cloudflare or Quick Tunnel | Saved | Yes |
| It answered on this network in the last 5 minutes, and the phone does not use cellular | Wi-Fi | Ready | Yes |
| Its tailnet route has a problem | The reason | The word of the reason | No |
| Its tailnet route gives no answer for 15 seconds | It did not answer through Tailscale | No Answer | No |
| All other Macs | It does not answer on this network | No Answer | No |

- The end of a local Session counts as an answer on this network. A Mac that ended the Session itself does not count, because Vetro closed there, sharing is off or the Mac refuses this device. A refusal stays until the Mac accepts a connection again. The first page still lets a person try it. A Mac that another device controls still counts.
- While the list shows, the phone reads the tailnet each 5 seconds. When the list opens, the phone tests a failed route again. It also tests the route of a Mac that sleeps again.
- In a Session, Commands has one row for Switch Mac (`VetroFunction.switchMac`). With no Session, the search of the first screen has no such row, because each Mac there opens with a tap. With more than one other Mac, a tap asks which Mac, and a Mac that does not answer is dim in that menu. The row is dim when no other Mac answers. When Commands opens, the phone tests the same routes again.

## The change

- The change uses the one connection path (`WorkspaceStore.connect(to:)`). There is no second handshake.
- The old Mac gets each release first. Then its connection closes, and only then the phone dials the new Mac.
- The connecting page shows from the end of the old Session until the welcome of the new Mac. The first page never shows between two Macs. While the phone reads the plan, the first page stays. The Mac says Connecting there, with Cancel. With no old Session, a Mac that sleeps or gives no answer keeps the first page (`docs/reference/b20-s10-first-screen-macs-contract.md`).
- The button of this page goes back to the old Mac. With no old Mac, it is Cancel. For 0.6 seconds after a new dial, the button takes no tap, so a double tap on Back does not cancel the way back.
- After a failure, the first page shows the reason and one row that goes back to the old Mac. Nothing connects by itself. Only when this device has no network, Vetro connects to the new Mac after the network returns.
- The way back is only in memory. A welcome, End Session or the removal of that Mac clears it. It stays when the way back itself stops or fails.
- App Lock or the background stops the attempt, and the phone shows nothing of the new Mac. The first page then says why the attempt stopped.

## What each Mac has of its own

- A different Mac starts at the size 1x. The same Mac keeps its zoom.
- The view, the keyboard, the display choice, the keys of the Shortcut Bar and View Only belong to the Mac.
- Mac Sound, Copy From Mac and the settings of the hand belong to the device.
- A Mac that said that it sleeps stays Asleep after the change.
- A file message belongs to its Mac and names it. The phone asks no question about a file before the change. `docs/reference/b05-s2-audio-filedrop-lanes-contract.md` gives the rules.

## Limits

- A Mac that wakes again stays Asleep in the list for 30 minutes at most. This network or a new Tailscale test shows it as Ready before that.
- No check runs during a Session. A Mac that needs a Cloudflare sign-in shows it until the first page checks the Mac again.
- An answer counts only on the network where it came. After a change of the network or a new start of the app, the first page asks each Mac one more time.
- A Mac that only its saved local address reaches shows as No Answer 5 minutes after its last answer. The first page can still connect to it.
- The dial can wait 5 seconds for an old local address before it uses Tailscale.
- When a person ends a Session and taps another Mac at once, the phone can dial while the old connection still closes. No input goes to the old Mac then. A stuck end of one Session never stops the connection to another Mac.

## Acceptance criteria

- Given two paired Macs, when a person chooses the other one, then the first Session ends before the second one starts [criterion:MAC-SWITCH-1].
- Given the change, then the old Mac gets each release and the new Mac gets no input [criterion:MAC-SWITCH-2].
- Given a Mac that does not answer, then its row shows the reason and does nothing [criterion:MAC-SWITCH-3].
- Given App Lock, then nothing of the new Mac shows before the lock opens [criterion:MAC-SWITCH-4].
- Given one paired Mac, then This Mac shows no list [criterion:MAC-SWITCH-5].
- Given a View Only Mac, then the new Session keeps that mode, and each Mac keeps its own setup [criterion:MAC-SWITCH-6].
- Given a failure or a second thought, then one tap goes back to the old Mac [criterion:MAC-SWITCH-7].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MAC-SWITCH-1 | `switch-ends-first`, `connecting-page`, `connecting-page-needs-plan` | `apps/ClientAppleTests/MacSwitchTests.swift` |
| MAC-SWITCH-1 | `switch-with-no-session` | `apps/ClientAppleTests/MacSwitchTests+Answers.swift` |
| MAC-SWITCH-2 | `switch-releases-input` | `apps/ClientAppleTests/MacSwitchTests.swift` |
| MAC-SWITCH-3 | `mac-choice-words`, `mac-choice-nearby-first`, `mac-choice-groups`, `switch-stale-status`, `mac-choice-closed`, `mac-choice-same-name`, `mac-choice-large-text`, `mac-choice-answered`, `mac-choice-commands-time`, `mac-choice-known-state` | `apps/ClientAppleTests/MacChoiceTests.swift` |
| MAC-SWITCH-3 | `switch-mac-unreachable` | `apps/ClientAppleUITests/MacSwitchUITests.swift` |
| MAC-SWITCH-3 | `switch-local-answer`, `switch-closed-mac`, `switch-refused-mac` | `apps/ClientAppleTests/MacSwitchTests+Answers.swift` |
| MAC-SWITCH-3 | `mac-check-again`, `mac-check-offline`, `mac-check-renew`, `mac-check-local`, `mac-check-old-answer`, `mac-check-asleep` | `apps/ClientAppleTests/MacCheckTests+LocalAnswers.swift` |
| MAC-SWITCH-4 | `switch-app-lock` | `apps/ClientAppleTests/MacSwitchTests.swift` |
| MAC-SWITCH-5 | `mac-choice-one-mac` | `apps/ClientAppleTests/MacChoiceTests.swift` |
| MAC-SWITCH-6 | `switch-view-only`, `switch-own-setup`, `switch-resets-zoom` | `apps/ClientAppleTests/MacSwitchTests.swift` |
| MAC-SWITCH-6 | `switch-after-sleep` | `apps/ClientAppleTests/MacSwitchTests+Answers.swift` |
| MAC-SWITCH-7 | `switch-fails-back`, `switch-back-while-dialling`, `mac-return-rule`, `mac-return-stays`, `switch-stops-with-reason` | `apps/ClientAppleTests/MacSwitchTests.swift` |
