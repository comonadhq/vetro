# B20/S16 Arrange Windows Contract

This document gives the rules of the Windows tool: One Window, two windows, All Windows and Bring Here (`#250`).
`docs/reference/b20-s2-device-display-contract.md` holds the Vetro Display. ADR 0011 holds the bytes of tag 63.

## What a tap does

| Tap | Result |
|---|---|
| One Window | The front window of any display fills the shown display |
| Side by Side, or One Above the Other | The last 2 windows of any display share the shown display |
| A name in All Windows | The same as One Window, for that window |
| A name with Bring Here | The window comes to the shown display, in front. It keeps its size, or it gets smaller to fit |
| A row of two windows | A menu of all windows changes that half. A choice of the other half swaps the two |

- The messages call the two arrangements One and Two (`WindowArrangement.one`, `.two`). This document uses these names for the work of the Mac.

- Each picture shows the result and the app names before the tap (`apps/ClientApple/UI/WindowPicturesCard.swift`).
- The phone sends the windows that it shows. The Mac never selects a different one.
- Two is left and right on a wide display, and top and bottom on a tall one. One rule in `CoreProtocol` decides it for both apps (`TwoWindowSplit`). The title of the picture follows the same rule.
- After a success, the sheet closes, the picture fits the screen, and VoiceOver reads the app names. A choice in a row of Two keeps the sheet open.
- When one window shows alone, the phone first shows the last display again. Then it sends the arrangement.

## The list

- The list has each window on the screens of the Mac from front to back. The windows on the shown display are first.
- The Mac leaves out its own windows and sheets. Minimized windows and windows on another Space are not in the list.
- The phone loads the list when the sheet opens, when the picture changes, when a block ends and after a failure. It has no timer, so a row does not move under a finger.
- A new list makes the names of the old list invalid. A request with an old name moves nothing. So the phone sends no request while a list is on its way. It finds the windows of the tap in the new list by the window number and the process number.
- A tap on the first screen can wait for its window. The sheet then asks for its list after that window opens or is gone.
- The old list (tag 13) gives no name from a locked Mac or a Mac with stopped sharing.

## When it does not work

| State | Pictures and list |
|---|---|
| The Mac is locked, a person stopped sharing, or Screen Recording is missing | The reason. The Mac sends no name |
| View-Only, or Accessibility is missing | The list stays. A tap shows the window alone and moves nothing |
| An older Vetro on the Mac | A row that opens Update Vetro on this Mac. The old list stays |
| A locked phone | The sheet closes, and the phone deletes the names |

| Answer of the Mac | One window | Two windows |
|---|---|---|
| macOS does not let Vetro move it | The window shows alone, and a line says why | A line in the sheet, and nothing moves |
| Accessibility for that app is off, or the app does not respond | The same | The same |
| The window is larger than the display | The window shows alone | The same |
| The window or the display is gone, or no answer comes in 10 seconds | A line in the sheet and a new list | The same |

Fit to iPhone also sends One, but it never shows a refused window alone. The own display of the Mac returns with the reason (`docs/reference/b20-s2-device-display-contract.md`).

## The Mac

- The Host uses only the public Accessibility interface (`Sources/AccessibilityReader/SystemWindowPort.swift`). No public call connects a window number to an Accessibility window.
- The Host compares the process, the frame within 2 points and the title. When two windows are equal, it asks which one is on top at a free point. It refuses when the answer is not clear.
- The Host finds all windows before it moves the first one. It writes the size, the place and, when necessary, the size again. Then it reads the frame.
- After 0.6 seconds, it reads the frame again and writes one more time when macOS moved the window.
- Before and after each write, the Host reads the displays again. A new shape gets a new place. When the display is gone, the windows go back.
- After a move and after a new shape, the Host looks at each window that it moved. This includes a window that a person moved on the Vetro Display. A title bar outside of all displays brings the window into the nearest display.
- That check is `WindowPlacement.reachable`. A return uses `WindowPlacement.returned`. Both use one function to put a window inside a visible area. After a new shape, this check needs only an unlocked Mac, like the return.
- A window that cannot fill its place goes to the center of it. When the first window needs more than its half, the second one gets the rest.
- One is active while its window is the front one on the shown display. Two is active while its windows are the front two. A sheet of these windows does not count.
- When a window does not fit, each window goes back to its place before the tap. A display that changes in the meantime gets a new place, as in a return.
- Before and after each wait, the Host makes sure that control is still permitted, the Mac is not locked and sharing is on. A password field does not stop a move.
- A window in full screen does not move. One shows it when it is already on the shown display.

## The return

- The Host remembers the first place of each window that it moves, and nobody else reads this record.
- At each end of the Session, the Host puts the windows back. It does the same before a Vetro Display goes away. This needs only an unlocked Mac, also in View-Only.
- First the Host looks which windows are still where it put them. A window that a person moved to a display that stays, stays there, and its record goes away.
- A window on the Vetro Display cannot stay there. It goes back, also when a person moved it or changed its size on that display.
- The Host waits at most 300 milliseconds, because the end of a Session has 750 milliseconds. A slow window goes back after that, with 5 tries in 5 seconds.
- Before each try, the Host looks at the window again. When a person moved it since then, it stays there, and its record goes away. A move that macOS made because a display went away or came back does not count.
- A record goes away when the window went back, or when the window is gone. After the last try on an unlocked Mac, each record goes away.
- A display can come back some seconds after an unlock. When the old display is missing, the Host keeps the record until the last try. After that, the window stays on a display that exists.
- When the visible area of the old display is different now, the window goes inside it, and it gets smaller when necessary. In all other cases, the first place is exact.
- The window also goes inside its old display when its title bar was on a different display that is gone now.
- On a locked Mac, the windows go back after the unlock. Nobody can move a window on a locked Mac, so a different frame after the unlock does not count as a move by a person.
- When the Vetro Display changes its shape, macOS moves its windows. The Host reads their new places and applies an active One or Two again.
- A Bring Here that still runs starts again for the new shape. An older window from Bring Here stays, when its title bar is on a display.
- A new tap for a window ends the claim of a person. At the end, that window goes back to its first place.
- A tap can come in the next Session while the last one still gives its windows back. The next Session then takes over this window with its first place. This also holds when that tap is refused.
- A tap can move a window away while the Vetro Display goes away. Then the window stays at its new place until the end of the Session. When macOS refuses that tap, the window still goes back to its first place.

## Limits

- Nobody moved a real window with this code yet. The tests use a model of the Mac windows. The walk below needs a person.
- The record of old places is in memory. When Vetro stops with a crash, the windows stay where they are.
- When hosting stops on a locked Mac, the windows stay where they are.
- When a person unplugs a real display, the Host cannot know who moved its windows before.
- Nobody measured how many apps fit on a Vetro Display with the size of an iPhone. Text Size in the same sheet makes the display larger.
- An app with a maximum size does not fill the display. Its window goes to the center.
- Stage Manager was not part of the tests.

## Acceptance criteria

- Given One, then the front window fills the shown display and is in front [criterion:WIN-ONE-1].
- Given Two, then two windows share the display, and the person can change each half [criterion:WIN-TWO-1].
- Given All Windows, then each window shows with its name, and a tap opens it [criterion:WIN-ALL-1].
- Given a window on another display and Bring Here, then it comes to the shown display [criterion:WIN-BRING-1].
- Given a window that macOS does not let the Host move, then the phone says so, and no other window moves [criterion:WIN-REFUSE-1].
- Given an end of the Session or of the Vetro Display, then each moved window goes back to a place that exists [criterion:WIN-RETURN-1].
- Given a move, a new shape or a return, then the title bar of each moved window is on a display [criterion:WIN-REACH-1].
- Given a locked Mac, View-Only or stopped sharing, then a tap on the phone moves nothing. A locked or stopped Mac sends no name [criterion:WIN-SAFE-1].
- Given VoiceOver and each of the nine languages, then each new control has a name, a value and a state [criterion:WIN-VOICE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| WIN-ONE-1 | `windows-one`, `windows-match` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-ONE-1 | `windows-layout`, `windows-center` | `Tests/AccessibilityReaderTests/WindowReturnTests.swift` |
| WIN-ONE-1 | `client-windows-tap`, `client-windows-from-window`, `client-windows-lost-display`, `client-windows-other-display`, `client-windows-old-answer`, `client-windows-free` | `apps/ClientAppleTests/ClientWindowsTests.swift` |
| WIN-TWO-1 | `windows-two` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-TWO-1 | `host-windows-arrange`, `host-windows-again` | `apps/HostMacTests/HostWindowsTests.swift` |
| WIN-TWO-1 | `client-windows-half`, `windows-titles` | `apps/ClientAppleTests/ClientWindowsTests.swift` |
| WIN-TWO-1 | `client-windows-new-names` | `apps/ClientAppleTests/ClientFitTapTests.swift` |
| WIN-ALL-1 | `windows-wire`, `windows-limits` | `Tests/CoreProtocolTests/WindowsProtocolTests.swift` |
| WIN-ALL-1 | `windows-list` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-ALL-1 | `host-windows-list` | `apps/HostMacTests/HostWindowsTests.swift` |
| WIN-ALL-1 | `client-windows-list`, `client-windows-old-mac`, `client-windows-unlock`, `windows-display-line` | `apps/ClientAppleTests/ClientWindowsTests.swift` |
| WIN-ALL-1 | `open-window-open-sheet` | `apps/ClientAppleTests/RecentWindowTests.swift` |
| WIN-BRING-1 | `windows-bring` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-REFUSE-1 | `windows-refusal`, `windows-put-back` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-REFUSE-1 | `windows-put-back-exact` | `Tests/AccessibilityReaderTests/WindowReachTests.swift` |
| WIN-REFUSE-1 | `host-windows-stale` | `apps/HostMacTests/HostWindowsTests.swift` |
| WIN-REFUSE-1 | `client-windows-refused`, `client-windows-two-refused`, `client-windows-no-answer`, `client-windows-late` | `apps/ClientAppleTests/ClientWindowsTests.swift` |
| WIN-RETURN-1 | `windows-return` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-RETURN-1 | `windows-return-slow`, `windows-return-shape`, `windows-return-refused`, `windows-return-person`, `windows-return-inside`, `windows-return-later`, `windows-return-late-display`, `windows-return-restored`, `windows-return-lost-display`, `windows-return-tap`, `windows-return-next-session`, `windows-return-refused-tap`, `windows-return-refused-next`, `windows-shape-race` | `Tests/AccessibilityReaderTests/WindowReturnTests.swift` |
| WIN-RETURN-1 | `host-windows-return`, `host-windows-display-off`, `host-windows-unlock`, `host-windows-moved-inside`, `host-windows-forget`, `host-windows-late-display` | `apps/HostMacTests/HostWindowsTests.swift` |
| WIN-RETURN-1 | `host-windows-locked-move`, `host-windows-restart` | `apps/HostMacTests/HostWindowsReturnTests.swift` |
| WIN-REACH-1 | `windows-reachable`, `windows-live-area`, `windows-bring-shape`, `windows-bring-ending`, `windows-final-check`, `windows-follow-check`, `windows-follow-moved`, `windows-display-gone`, `windows-return-smaller`, `windows-return-title-bar`, `windows-return-check`, `windows-put-back-smaller`, `windows-put-back-race` | `Tests/AccessibilityReaderTests/WindowReachTests.swift` |
| WIN-SAFE-1 | `windows-direction` | `Tests/CoreProtocolTests/WindowsProtocolTests.swift` |
| WIN-SAFE-1 | `windows-lost-control` | `Tests/AccessibilityReaderTests/WindowArrangerTests.swift` |
| WIN-SAFE-1 | `host-windows-blocked`, `host-windows-view-only`, `host-windows-send` | `apps/HostMacTests/HostWindowsTests.swift` |
| WIN-SAFE-1 | `client-windows-view-only`, `client-windows-lock` | `apps/ClientAppleTests/ClientWindowsTests.swift` |
| WIN-VOICE-1 | `client-string-catalog` | `apps/ClientAppleTests/StringCatalogTests.swift` |
| WIN-VOICE-1 | `client-voiceover-audit` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Open 5 different apps. Turn on Fit to iPhone. | The front window fills the picture. |
| 2 | Tap One Above the Other, then change each half in the sheet. | Two windows share the display with no gap. |
| 3 | Do step 2 with each Text Size. Write down each app that is too large. | The sheet names the app, and no window moves. |
| 4 | Tap Bring Here for a window on the Mac display. | The window comes to the phone, in front. |
| 5 | Move one of the windows on the Mac by hand. End the Session. | That window stays. The others go back to their old places. |
| 6 | Lock the Mac, end the Session, then unlock the Mac. | The windows go back after the unlock. |
| 7 | In System Settings, permit Accessibility only for some apps. Tap One Window for a different app. | The window shows alone, and a line names the app. |
| 8 | Do steps 1 to 5 with Stage Manager on. | Write down each window that does not move. |
| 9 | Tap Bring Here for a window at the bottom of the Mac display. Rotate the phone at once. | The picture shows the full title bar of the window. |
| 10 | Tap One Window for a window on an external monitor. Lock the Mac and end the Session. When the monitor is in standby, unlock the Mac. | The window goes back to its old place on the monitor. |

## Formal model

`formal/ArrangeWindowsSafety.tla` has one window, one Session, one Vetro Display, one home display and the lock of the Mac.
Both displays can go away and come back. A tap puts the window on the Vetro Display or on a display of the Mac.
It has these rules:

- A tap moves a window only with permission and on an unlocked Mac. The return needs only an unlocked Mac.
- When the Vetro Display goes away, the Host has a claim on each window of that display. A move by a person inside that display does not change this.
- The end of a Session claims each window that a tap moved and that no person moved away.
- A new tap for a window ends its return. The window then stays until its display goes away or the Session ends.
- A window that a person moved to a display that stays, stays there until the next tap for it.
- A move by macOS on a locked Mac or after a change of a display does not end a return.
- After the return, each moved window is on a display that exists.
- A claimed window comes back when the Mac stays unlocked and the home display stays. With no home display, the last try ends the record.

The Host looks at a window only at each try. So it can take these moves by a person for a move by macOS, and the model leaves them out:

- A move after a display went away or came back and before the next try.
- A move after a try, when a display goes away or comes back before the next try.
- A move after a try, when a person locks the Mac before the next try.

The model also has no tap that macOS refuses, no new shape of the Vetro Display and no app that gives no answer. Tests hold them.
The claim and the end of the Vetro Display are one step in the model. So the model has no tap that starts between them.
