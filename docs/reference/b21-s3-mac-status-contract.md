# B21/S3 Mac Status Widget Contract

This document gives the rules of the widget that shows disk and memory of a paired Mac (`#243`). Its name in the gallery is Computer Status, and its kind is `uk.co.comonad.vetro.widget.status`.
The widget that opens a Mac and has Lock and Sleep stays beside it, with its own kind and no change (`docs/reference/b08-s1-os-surfaces-contract.md`).
`docs/adr/0012-short-noise-power-action.md` holds the short connection.
`docs/reference/b08-s1-os-surfaces-contract.md` holds the rules for links, Control Center and Siri.

## What the widget shows

- The widget has three sizes: small, medium and the rectangle of the Lock Screen (`apps/ClientApple/WidgetShared/MacStatusView.swift`).
- One large number leads: the free disk space. A thin line below it shows the free share of the disk. The free memory is second. The medium size also has the processor, the battery and Clean.
- Each size has one form of words. Medium has Free Disk Space and Free Memory. Small and the Lock Screen have Disk free and Memory free.
- VoiceOver says the free part and the total of the disk, so nobody takes the line for the used part.
- Each reading shows its time. The time is from the clock of the phone when the answer arrives.
- After 30 minutes, the digits get thin and gray, and the line gets hollow. The time of the reading stays and says how old it is. A reading from the future is old too.
- A reading from another day has its date, in the format and the language of the person.
- No Answer shows for 30 minutes after a failed refresh. The last numbers stay, but they are not bold, and the line is hollow.
- A Mac with no battery shows no battery. The widget has no color or word that judges a number, because nobody measured a limit.

## Names

- The status widget shows no name of a Mac, a group or a person. iOS can show a Home Screen widget on a locked phone, and the setting of the person decides about hidden content.
- Apple redacts a private part on a locked iPhone only when the person changed a setting. Data protection hides all widgets of the extension, also the Lock Screen numbers. So a name is not safe here.
- With two or more Macs, the widget shows the kind of the Mac as a symbol. The name shows only in the edit page of iOS.
- The words of the widget grow with the text size of iOS up to the size `xLarge`. A larger word pushes the number below the size of its label.
- The record of a reading holds no name (`apps/ClientApple/WidgetShared/WidgetMacStatus.swift`).
- A person can select the symbol in Mac Kind, in the details of the Mac. The widget shows the new symbol at once, so two Macs can look different.
- With exactly one Mac, the widget needs no choice. With more Macs and no choice, it asks for one and never guesses.

## Refresh

- Refresh runs in the process of the app with no window, because the keys are in the Keychain of the app (`RefreshHostStatusIntent`).
- iOS asks for an unlocked phone first. The App Lock does not stop a refresh, because the answer has no name, file or app.
- The app finds the address with the rule of the first answer (`docs/reference/first-answer-contract.md`).
- The addresses are the saved ones and the Mac that Bonjour finds now. So a Mac with a new address in the same network gives its reading.
- The request goes to one address at a time, and all of it ends after 6 seconds (`Sources/NetworkAdapters/HostStatusClient.swift`).
- A second tap joins the first request.
- A route that opens slowly does not hold the first answer or the time limit. Its path closes when it opens later.
- The start of a Session dials nothing for the widget. The app saves a resource sample of the Session as the reading, at most one time in 60 seconds.
- A sample ends a refresh that still runs, so a late No Answer does not hide the reading of an open Session.
- The first sample of a Session covers no known time, so its reading has no processor load. The widget shows no processor then.

## Answers

| Answer | What the phone saves |
|---|---|
| A reading | The reading. A failure and a refusal go away |
| No answer, a busy Mac or an answer with no proof | The time of the try |
| A proven removal, another protocol version, or no plan | The reason, and the reading goes away |
| An older Vetro on the Mac, with no reading | The reason. The widget says Update Vetro on this Mac and keeps Refresh |
| An older Vetro on the Mac, with a reading | The time of the try. A Mac that gave a reading knows this request, so the answer is not proven |
| A locked phone or an unknown Mac | Nothing |

- Only an answer that the key of the Mac proves can delete a reading.
- When a person removes a Mac from the app, its record goes away. An answer that comes later writes nothing.

## Clean

- Clean is a link and removes nothing. It opens `vetro://clean?host=<UUID>`, with exactly one item.
- The app asks for Face ID when the App Lock is on, connects to that Mac and opens Free Up Space.
- With an open Session, the other sheets close and Free Up Space stays open. A tap that did not start a Session opens nothing later.
- In View-Only and on a locked Mac, Free Up Space stays closed. The open Session shows its banner with the reason and the next step.

## The Mac

- The short connection has a mode of its own, `0x05`. It takes one question and gives one answer.
- The Mac checks the phone before it reads and before it answers. A stranger and a removed phone get nothing.
- A Mac in View-Only or with a locked screen answers too, because the request only reads. It makes 0 power calls and does not change a Session.
- The processor load covers the last 500 milliseconds. When the Mac cannot read its disk or memory, it says that it is not ready.
- At most 4 status requests of paired phones run at the same time. A phone that the Mac refuses takes no place. They have a limit of their own, so they never stop a Lock.
- A phone takes its place only after it confirmed the connection. So a copy of its first message takes no place, also none of the 8 places for Lock and Sleep. When no place is free, the Mac says so inside the Noise channel.

## Acceptance criteria

- Given a paired phone that asks, then the Mac gives one reading and does not change the Session or the power state [criterion:STATUS-ANSWER-1].
- Given a stranger, a removed phone or another message, then the Mac reads nothing [criterion:STATUS-SAFE-1].
- Given copies of the first message of a paired phone, then they take 0 places, and the real phone gets its answer [criterion:STATUS-PLACE-1].
- Given several addresses, then the request goes one time to the first one that answers. One time limit ends the search [criterion:STATUS-TIME-1].
- Given a reading, then the widget shows its time, and it is old after 30 minutes [criterion:STATUS-AGE-1].
- Given a refresh, then the phone saves a reading, a failure or a proven refusal as in the table [criterion:STATUS-REFRESH-1].
- Given a Mac with a new address in the same network, then a refresh gives its reading. A device with a copied name gets no request [criterion:STATUS-SOURCE-1].
- Given a new Session, then its sample is the reading, with no dial, and a late answer changes nothing [criterion:STATUS-SOURCE-2].
- Given a locked phone, then the widget shows 0 names, and a refresh sends nothing [criterion:STATUS-PRIVATE-1].
- Given a tap on Clean, then Free Up Space opens on that Mac, or the Session shows why not, and nothing goes [criterion:STATUS-CLEAN-1].
- Given VoiceOver, then Refresh and Clean have their names in each size that shows them [criterion:STATUS-VOICE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| STATUS-ANSWER-1 | `status-answer` | `Tests/NetworkAdaptersTests/HostStatusRequestTests.swift` |
| STATUS-ANSWER-1 | `host-status-answer`, `host-status-not-ready` | `apps/HostMacTests/HostStatusReadingTests.swift` |
| STATUS-SAFE-1 | `status-only-paired`, `status-one-message`, `status-stalled`, `status-removed-late`, `status-places` | `Tests/NetworkAdaptersTests/HostStatusRequestTests.swift` |
| STATUS-SAFE-1 | `status-wire`, `status-no-session` | `Tests/CoreProtocolTests/HostStatusProtocolTests.swift` |
| STATUS-PLACE-1 | `short-replay-no-place` | `Tests/NetworkAdaptersTests/HostStatusRequestTests.swift` |
| STATUS-TIME-1 | `status-first-route`, `status-time-limit` | `Tests/NetworkAdaptersTests/HostStatusRequestTests.swift` |
| STATUS-TIME-1 | `tailnet-dial-cancel` | `Tests/NetworkAdaptersTests/ClientTailnetTests.swift` |
| STATUS-AGE-1 | `widget-status-state`, `widget-status-speech`, `widget-status-date` | `apps/ClientAppleTests/MacStatusWidgetTests.swift` |
| STATUS-REFRESH-1 | `widget-refresh`, `widget-refresh-app-lock`, `widget-refresh-no-plan` | `apps/ClientAppleTests/MacStatusRefreshTests.swift` |
| STATUS-REFRESH-1 | `widget-status-record`, `widget-status-too-old` | `apps/ClientAppleTests/MacStatusWidgetTests.swift` |
| STATUS-SOURCE-1 | `widget-refresh-nearby` | `apps/ClientAppleTests/MacStatusSourceTests.swift` |
| STATUS-SOURCE-1 | `status-nearby-stranger` | `Tests/NetworkAdaptersTests/HostStatusRequestTests.swift` |
| STATUS-SOURCE-2 | `widget-session-reading`, `widget-sample-ends-refresh` | `apps/ClientAppleTests/MacStatusSourceTests.swift` |
| STATUS-PRIVATE-1 | `widget-refresh-locked` | `apps/ClientAppleTests/MacStatusRefreshTests.swift` |
| STATUS-PRIVATE-1 | `widget-status-choice` | `apps/ClientAppleTests/MacStatusWidgetTests.swift` |
| STATUS-PRIVATE-1 | `widget-snapshot-and-lockscreen-safety` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` |
| STATUS-CLEAN-1 | `widget-clean-link`, `widget-clean-connected`, `widget-clean-cancelled`, `widget-clean-view-only`, `widget-clean-locked` | `apps/ClientAppleTests/MacStatusRefreshTests.swift` |
| STATUS-CLEAN-1 | `widget-invalid-launch-refused` | `apps/ClientAppleTests/WidgetSnapshotStoreTests.swift` |
| STATUS-VOICE-1 | `widget-control-names` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |

## Walk on a real iPhone

| Step | Action | Expected |
|---|---|---|
| 1 | Install a Release build. Add the small and the medium widget. Close the app. Tap Refresh. | New numbers show in 10 seconds or less. |
| 2 | Turn the Mac off. Tap Refresh two times. | No Answer shows in 10 seconds or less, and the second tap works. |
| 3 | Lock the phone. Look at the Lock Screen widget, StandBy and Today View, with `Allow Access When Locked` on and off, also with VoiceOver. | No Mac name shows. When iOS hides the numbers, VoiceOver does not read them. |
| 4 | Lock the phone and tap Refresh in StandBy. | iOS asks for Face ID or the passcode first. |
| 5 | Wait 30 minutes. | The digits are thin, and the time of the reading shows. |
| 6 | Tap Clean. | Free Up Space opens on that Mac, and nothing goes before Delete. |

## Formal model

`formal/MacStatusSafety.tla` has one Mac, one phone and one clock.
It has these rules:

- The widget never shows an old reading as a new one.
- A proven refusal leaves no numbers, and an answer with no proof deletes nothing.
- A status request never changes the Session or the power state.
