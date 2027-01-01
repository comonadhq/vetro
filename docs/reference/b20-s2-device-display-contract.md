# B20/S2 Device Display Contract

This document gives the rules of the Vetro Display: its shape, its text size and the time when the phone asks for it (`#242`).
A person starts it with Fit to iPhone or Fit to iPad. The list of displays calls it Vetro Display.
The plan in `docs/plans/vetro-v1/B20.md` holds the decisions. `docs/adr/0007-virtual-display-and-media-channels.md` holds the private display code.

## Size

- One rule gives the size on each device. The Mac size is the region of the picture times 0.8 (Large), 1 (Standard) or 1.25 (More Space). On an iPhone, it is 1.6 times more.
- The short side is 480 Mac points or more, and the long side is 640 or more. For a small region, all three sizes grow by the same factor, so they stay different.
- In a tall and narrow window, the three sizes share the range that the Mac permits. When that range is empty, Text Size stays in the sheet, is dim and gives the reason.
- The phone calculates the size (`apps/ClientApple/Layout/DisplayFit.swift`). It sends two pixels for each Mac point.
- The Mac keeps the shape of the request. Its limit is 2560 x 1600 points, and each side is 320 points or more (`RetinaDisplayMode.resolve`).
- The Host captures the Vetro Display at its real pixels. It captures a Mac display at its points.

| Device and view | Region | Large | Standard | More Space |
|---|---|---|---|---|
| iPhone 402 x 874, landscape | 750 x 402 | 960 x 514 | 1200 x 644 | 1500 x 804 |
| iPhone 402 x 874, portrait, Split | 402 x 301 | 642 x 480 | 802 x 600 | 1002 x 750 |
| iPad 1210 x 834, landscape | 1210 x 834 | 968 x 668 | 1210 x 834 | 1512 x 1042 |

At Large, an iPhone in landscape shows 13-point Mac text at 10.1 points. At Standard, it shows the text at 8.1 points.

## Region

- An iPad in Full uses the whole window.
- An iPhone in Full uses the screen without the corner areas at both ends of the long side. The round corners then do not hide the Apple menu and the clock.
- In Full, the picture of the Vetro Display uses 95 percent or more of an iPad in each direction. On an iPhone in landscape, it uses 80 percent or more. A Mac display of another shape has bands.
- An open foldable has no safe area at its sides. The rule then uses the space at the bottom edge, which is 34 points on the simulator.
- The keyboard of the phone does not change the region. With a hardware keyboard, iOS shows a small bar or nothing, and this does not change the region either.
- The Mac keyboard in Full does not change the region, because a person opens it often. On a narrow screen the picture then sits above the keys, with bands at its sides. The view decides the region (`FoldGeometryAdapter.resolvePose`), also while Full with keys has the layout of Split.
- The zoom of the picture does not change the region.
- In Split, the region is the place of a 4:3 picture. The shape of the present picture has no effect, so a new display cannot cause a next one.
- The picture fills a rest of 0.5 percent or less, because the Mac size has even numbers. The pointer and the taps use the same frame as the picture.

## Requests

- After a rotate, a fold or a move of the divider, the phone waits until the region stays the same for 300 ms. Then it sends one request.
- While a request is open, the phone sends no second automatic one. A tap of the person replaces an open request, and the Mac does the two in order. After the answer, it sends the newest size when that size is different from the last sent size.
- The phone compares with the last size that it sent, not with the answer. A size that the Mac refused does not go out again before the region or the text size changes.
- After each refusal of a text size, the sheet goes back to the last size that the Mac accepted.
- A request releases the held keys. It does not pause the keyboard.
- An automatic request waits while a drag holds an item, because the Mac drops the item for a new display. It goes out after the person drops the item.
- An automatic request goes out in two cases only. It is the first request of a Session with a saved display, or the Vetro Display is on the screen.
- The phone asks for the list of windows before the first request of a Session. When the Mac has a display, this request needs a window, and with no window no request goes out. When the Mac reports no display, the request needs no window.
- When the person selects a display or a window first, the saved display does not come by itself in that Session.
- No automatic request goes out while the app is in the background or the Mac blocks input. A password field does not hold it.

## Choice

- The phone saves the choice for each Mac: on or off, and the text size. It saves "on" when the Mac shows the display, so a refused first try stays off.
- When the Mac answers that it cannot make the display, the choice goes off, and the next Session sends nothing.
- The next Session and the return after a lost link use the choice. It goes away with the Pairing.
- They bring the front window with the steps of Fit to iPhone, but they change no view and show no message after a success.
- On a Mac with a display, the own display stays when there is no window. It also stays with no answer and with a Mac app that cannot move windows. No message shows, and the choice stays on.
- The phone tries again after the next change of its shape or of the picture, and after a block. A choice of a display or a window by the person ends this.
- When the window does not come, the Vetro Display goes away and the reason shows. The choice stays on for the next Session. On a Mac with no display of its own, the Vetro Display stays.
- The first text size is Large on an iPhone and Standard on an iPad.

## Fit to iPhone

- The switch in Windows and the pill beside the V button start the same steps (`apps/ClientApple/State/FitState.swift`). `WorkspaceStore+Fit.swift` does the work of each step.

| Step | What the phone does |
|---|---|
| 1 | It asks for the list of windows. The first window is the front one |
| 2 | On an iPhone, it changes to Full with no keyboard. An iPad keeps its view |
| 3 | It asks for the Vetro Display one time, in the shape of Full |
| 4 | It asks for the list again, because the names of the first list can be old |
| 5 | It puts the front window on the display, as One Window does |
| 6 | A message says that the Mac fits this device, with the button Undo for 6 seconds |

- A window that is too large gets a larger display, first at Standard and then at More Space. The phone does not save this size. After the third display, the fit goes back.
- When a step fails, the phone goes back. The old view, the display of the Mac before the fit and the reason show. So no person stays on an empty display.
- Undo goes back in the same way and gives no reason. The windows return to their old places.
- App Lock during a step also goes back. A tap on a display or a window during a step ends the steps, and that picture stays. The phone gives back the old view and the keyboard.
- The displays take a tap in each step, and the windows take one until the phone goes back. While the Mac makes the Vetro Display, a tap on a window first shows the earlier display again.
- While a new list of windows is on its way, a tap on a window waits for it. The phone then sends the same window with its new name.
- When the link drops or the Session ends during a step, the phone gives back the old view and the keyboard.
- A Mac that has a display and no window, a locked Mac and an older Mac app get no request. A person then reads the reason.
- The setup window of Vetro for Mac is not in the list. When it is the only window, the phone says that the Mac shows no window.

### A Mac with no display

- A Mac mini with no monitor reports no display, so the phone has no picture. The message then says that Vetro can make a display for this device, and its button is Fit to iPhone or Fit to iPad.
- The button starts the steps of the fit. They need no window, and an empty list does not end them. When the Mac has a window, the window comes to the display.
- A window that does not come shows its reason, and the display stays, because the Mac has no other picture. Only Undo, App Lock or a choice of the person ends it.
- The same rule holds when the last monitor goes away during the steps. The phone reads the list of displays again at the failure.
- The button goes away while the steps run. When the picture comes, the message goes away.
- A Mac that blocks the display and an older Mac app get no button. The message then says to open the lid or to connect a display.

### The pill

- The pill is off in each build. Only the key `uk.co.comonad.vetro.client.fitOffer` in the defaults of the phone app turns it on, because nobody proved the Vetro Display on a real Mac. The switch in Windows needs no key and is off at first.
- The pill shows while 13-point Mac text is smaller than 8 points on the phone (`FitFacts`). It shows in the first 3 Sessions that can use it, and not during the practice, on a blocked Mac or with a saved display.
- It stands in the row of the zoom pill (`b20-s1-screen-models-contract.md`). While the steps run, it says "Fitting…" and takes no tap. In its first 0.7 seconds, a tap does nothing.

## Windows sheet

- The Windows tool opens one sheet (`docs/reference/b20-s16-arrange-windows-contract.md`). The first card has the switch Fit to iPhone and Text Size. Then come the windows, the displays and Tell Me When It Is Done. The last card has the functions for the screens of the Mac.
- The switch shows if the Mac has the display, also while a window or another display is on the screen. It is on while the steps of the fit run.
- With no Vetro Display, a locked Mac and an older Mac app make the switch dim, because no window can come. A display that is on can always go off.
- Text Size works while the Vetro Display is on the screen. At other times it is dim, gives the reason and shows no sizes (`docs/reference/b20-s9-function-search-contract.md`). Each choice is a button of 76 points with a check mark, and VoiceOver reads its name and state.
- The list of displays always shows. A tap on a display ends Focus Window.
- Each display has one line: "Shown now", "In the shape of this iPhone" for the Vetro Display, or its size. The Mac names its displays only Display 1 and Display 2, so the size tells them apart.
- When the switch goes off while a window or another display is on the screen, that picture stays.

## Mac side

- A change of the displays waits while a request is open. The Host runs one check after the answer.
- When a window closes while a request is open, the request gets its answer first. Then the Host shows a display only when no picture is left.
- The Host reads the list of displays and the click area first, and then decides with no wait between.
- When the active display has a new size or a new place, the Host starts the same picture again with a new click area.
- A new number of pixels also starts the picture of a Vetro Display again. After the start, the Host sends the present list of displays.
- When a Mac with no display gets a display during a Session, the Host starts the picture of that display. The phone needs no tap.
- Before the welcome, a display change waits. One check runs after the welcome.
- When a new size gives no picture, the Host tries one more time and then answers.
- Each start obeys a stop of the sharing. A stop that arrives during a start ends it. Only a later choice of the phone starts a picture again.

## Limits

- Nobody tried a real Mac with no monitor yet. When macOS reports a display of its own there, the rules for a Mac with a display apply.
- Nobody measured the time of a change on a real Mac and a real phone yet. The tests prove the 300 ms wait and the order, not the 2 seconds.
- macOS decides where the windows go after a new size. The Host moves only the windows of an active One or Two. After a first display, the phone sends One.
- At Large, an upright iPhone has 514 Mac points. Many Mac windows cannot get so narrow, and nobody measured which apps need a larger display.
- When a person turns View-Only on at the Mac during a fit, the Mac can refuse the end of the display. The switch in Windows then turns it off after View-Only ends.
- An iPhone in portrait in Split shows 13-point text at 8.1 points at Large, because a Mac display needs 640 points.
- `docs/reference/b20-s5-only-this-display-contract.md` holds the layout with only the Vetro Display. It is off until a report from a real Mac passes.

## Acceptance criteria

- Given a device and a view, then the Mac display fills the region with a rest of 0.5 percent or less [criterion:DISP-SHAPE-1].
- Given an iPhone in landscape, then Large shows 13-point Mac text at 10 points or more, and the picture is sharp [criterion:DISP-TEXT-1].
- Given changes of the region, then one request goes out, and a refused size does not go out again [criterion:DISP-ONE-1].
- Given a window, another display, a blocked Mac, a locked item or the background, then no automatic request goes out [criterion:DISP-AWAY-1].
- Given a choice for one Mac, then the next Session asks for the front window and for the display one time. The window is then on the display. With no window, the own display of the Mac stays. A Mac with no display gets the Vetro Display with no window [criterion:DISP-KEEP-1].
- Given one tap on Fit to iPhone, then one display in the shape of Full shows with the front window on it. On a Mac with no display, the message has this button, and the display shows with no window too [criterion:DISP-FIT-1].
- Given a failure or App Lock in a step of the fit, then no empty Vetro Display stays on a Mac with a display. On a Mac with no display, a failure of the window keeps it. A failure shows its reason [criterion:DISP-FIT-2].
- Given Undo, then the old view, the old display and the old choice are back [criterion:DISP-FIT-3].
- Given the key and Mac text that is too small, then the pill shows in 3 Sessions at a free place. With no key, no pill shows [criterion:DISP-FIT-4].
- Given a display change on the Mac, then an open request keeps its answer and clicks go to the right place. The first display of a Mac gives its picture [criterion:DISP-MAC-1].
- Given a stop at the Mac during a start or a display request, then no picture follows [criterion:DISP-STOP-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| DISP-SHAPE-1 | `device-display-shape` | `Tests/CoreProtocolTests/CaptureSurfaceTests.swift` |
| DISP-SHAPE-1 | `device-display-fill`, `device-display-pad`, `device-display-rest`, `device-display-no-loop`, `device-display-corners`, `device-display-fold`, `device-display-share`, `device-display-no-zoom`, `device-display-full-keyboard` | `apps/ClientAppleTests/DisplayFitTests.swift` |
| DISP-SHAPE-1 | `device-display-view`, `device-display-ios-keyboard` | `apps/ClientAppleTests/DeviceDisplayViewTests.swift` |
| DISP-TEXT-1 | `device-display-text`, `device-display-narrow` | `apps/ClientAppleTests/DisplayFitTests.swift` |
| DISP-TEXT-1 | `host-vetro-scale` | `apps/HostMacTests/HostVetroDisplayTests.swift` |
| DISP-TEXT-1 | `device-display-pixels` | `Tests/CapturePipelineTests/VetroDisplayPixelTests.swift` |
| DISP-ONE-1 | `device-display-one`, `device-display-refused`, `device-display-text-back`, `device-display-text-turn`, `device-display-keys` | `apps/ClientAppleTests/ClientDeviceDisplayTests.swift` |
| DISP-ONE-1 | `host-vetro-second-start` | `apps/HostMacTests/HostVetroDisplayTests.swift` |
| DISP-AWAY-1 | `device-display-away`, `device-display-blocked`, `device-display-first`, `device-display-drag-lock` | `apps/ClientAppleTests/ClientDeviceDisplayTests.swift` |
| DISP-AWAY-1 | `host-vetro-off-unseen` | `apps/HostMacTests/HostVetroDisplayTests.swift` |
| DISP-KEEP-1 | `device-display-kept`, `device-display-switch`, `device-display-gone` | `apps/ClientAppleTests/ClientDeviceDisplayTests.swift` |
| DISP-KEEP-1 | `client-fit-next-session`, `client-fit-next-session-empty`, `client-fit-next-session-refused`, `client-fit-return`, `client-fit-after-unlock` | `apps/ClientAppleTests/ClientFitTests.swift` |
| DISP-KEEP-1 | `client-fit-no-display-saved` | `apps/ClientAppleTests/ClientFitNoDisplayTests.swift` |
| DISP-KEEP-1 | `fit-steps-saved` | `apps/ClientAppleTests/FitStateTests.swift` |
| DISP-FIT-1 | `client-fit-no-display`, `client-fit-no-display-older`, `client-fit-window-lookup` | `apps/ClientAppleTests/ClientFitNoDisplayTests.swift` |
| DISP-FIT-1 | `fit-steps`, `fit-total`, `fit-larger-display`, `fit-steps-no-display` | `apps/ClientAppleTests/FitStateTests.swift` |
| DISP-FIT-1 | `client-fit-one-tap`, `client-fit-closed-page`, `client-fit-switch-off`, `client-fit-too-large` | `apps/ClientAppleTests/ClientFitTests.swift` |
| DISP-FIT-1 | `fit-device-name` | `apps/ClientAppleTests/FitOfferTests.swift` |
| DISP-FIT-1 | `windows-fit-first` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |
| DISP-FIT-2 | `fit-never-empty`, `fit-steps-back`, `fit-steps-none`, `fit-leave-view`, `fit-keeps-only-display`, `fit-monitor-gone` | `apps/ClientAppleTests/FitStateTests.swift` |
| DISP-FIT-2 | `client-fit-monitor-gone` | `apps/ClientAppleTests/ClientFitNoDisplayTests.swift` |
| DISP-FIT-2 | `client-fit-refused`, `client-fit-no-window`, `client-fit-locked`, `client-fit-other-display`, `client-fit-other-window` | `apps/ClientAppleTests/ClientFitTests.swift` |
| DISP-FIT-2 | `client-fit-window-new-name`, `client-fit-window-no-list` | `apps/ClientAppleTests/ClientFitTapTests.swift` |
| DISP-FIT-3 | `client-fit-undo` | `apps/ClientAppleTests/ClientFitTests.swift` |
| DISP-FIT-3 | `fit-message-undo` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |
| DISP-FIT-4 | `fit-offer-rule`, `fit-offer-sessions`, `fit-offer-key` | `apps/ClientAppleTests/FitOfferTests.swift` |
| DISP-FIT-4 | `session-places-fit-pill` | `apps/ClientAppleTests/SessionPlacesTests+Pills.swift` |
| DISP-FIT-4 | `fit-pill-hit` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |
| DISP-MAC-1 | `host-display-set-waits`, `host-display-set-late`, `host-display-set-area`, `host-display-set-welcome`, `host-display-set-list`, `host-display-set-first` | `apps/HostMacTests/HostDisplaySetTests.swift` |
| DISP-MAC-1 | `host-vetro-window-closes`, `host-vetro-window-start`, `host-vetro-window-gone` | `apps/HostMacTests/HostVetroDisplayTests.swift` |
| DISP-STOP-1 | `host-display-set-stop` | `apps/HostMacTests/HostDisplaySetTests.swift` |
| DISP-STOP-1 | `host-vetro-stop`, `host-vetro-stop-window`, `host-vetro-stop-look` | `apps/HostMacTests/HostVetroDisplayTests.swift` |

## Walk on a real Mac

A person does this walk with a real Mac and a real iPhone. The present release candidate of Vetro for Mac is sufficient, because the Host does not change.

Do this first:

1. Allow Accessibility and Screen Recording for Vetro on the Mac.
2. Run the phone app from Xcode with the launch argument `-uk.co.comonad.vetro.client.fitOffer YES`.
3. Add the launch argument `-uk.co.comonad.vetro.client.fitOfferSessions 0`. The count of 3 Sessions then starts again with each start of the app. Start the app again when the pill is gone.
4. Finish or skip the practice.
5. Open Notes, Safari, Mail, Finder, System Settings and one large app such as Xcode.
6. Take a screenshot of the Mac desktop. Write down the Mac, the macOS version, the iPhone and the displays.

| Step | Action | Expected |
|---|---|---|
| 1 | Hold the iPhone upright in Split and put Notes in front. Tap the pill Fit to iPhone. | The pill stands beside the V button and covers no handle. It says "Fitting…". Then the whole screen shows Notes and the message with Undo. Write down the seconds from the tap to the sharp picture, and how many times the picture changed. |
| 2 | Read a normal line of Notes at arm's length with no zoom. | A person can read it. The Apple menu and the clock are not behind a corner. |
| 3 | Turn the fit off in Windows. Do step 1 again and tap Undo in 6 seconds. | Split with the keyboard returns. The Mac shows the same display as before. Notes is at its old place and size, as in the screenshot. The switch in Windows is off. |
| 4 | Do step 1 with Safari, Mail, Finder, System Settings and Xcode in front. After each fit, turn it off in Windows. | Write down for each app the text size at the end, or the text of the refusal. After a refusal, the own display of the Mac is back. |
| 5 | Put Safari in full screen on the Mac and tap the pill. | The own display is back, and one line names Safari. |
| 6 | Close all windows and tap the pill. | The phone says "The Mac shows no window now. Open one on the Mac." The display does not change. |
| 7 | Fit Notes and turn the iPhone 5 times. | Each shape comes in 2 seconds, and Notes fills it. |
| 8 | End the Session. | Each window is back in 1 second. `system_profiler SPDisplaysDataType` on the Mac names no Vetro display. |
| 9 | Fit Notes, end the Session and connect again 5 times. Put a different window in front each time. | First the own display shows, then the fitted display with that window. No message shows, and the desktop is never empty. |
| 10 | Lock the Mac with Control-Command-Q and end the Session. Connect and unlock from the phone. | The lock screen shows on the own display. Then the fitted display shows with the front window. |
| 11 | Close all windows, end the Session and connect. | The own display shows, and no empty display comes. |
| 12 | During a fitted Session, turn on Airplane Mode for 10 seconds. | The return shows the fitted display with a window. |
| 13 | Turn the fit off and turn App Lock on. Tap the pill and press the side button of the iPhone in 1 second. Unlock the iPhone. | No empty display shows. |
| 14 | With two displays, show display 2, fit, then tap Undo. | Display 2 is back. |
| 15 | Turn View-Only on at the Mac. | The pill is gone. The switch in Windows is dim and gives its reason. |
| 16 | Turn View-Only off. Fit, then force-quit Vetro for Mac. | The display goes away, and a person can reach each window. Write down what macOS did with them. |
| 17 | Do steps 1, 3 and 9 on an iPad in Full. With no pill, use the switch in Windows. | The view does not change, and the Mac picture has no band. |
| 18 | Do steps 1 and 3 with Stage Manager on. | Write down the result. |
| 19 | Fit on an iPhone in landscape and select each text size in Windows. | At Large, a person reads the menu bar with no zoom. The Apple menu is not behind a corner. |
| 20 | Turn View-Only on, select a window in Windows, then turn the phone. | The window stays on the screen. |
| 21 | Unplug a display of the Mac during a Session. | Clicks go to the right place. |
| 22 | Use a Mac mini. Close all windows, disconnect its monitor and connect from the phone. Tap Fit to iPhone in the message. End the Session and connect again. | The phone shows the Mac desktop in the shape of the iPhone. The next Session shows it with no tap. Write down which displays macOS reports with no monitor. |

The result decides what each person gets:

- When steps 1 to 3 and 8 to 13 all pass, remove the key. The pill then shows for each person.
- When step 3, 8 or 16 loses a window or leaves a display, the pill stays off. The switch in Windows then goes behind the same key.

## Formal model

`formal/DeviceDisplay.tla` has the timer, the open request, the answer, a display change and a stop at the Mac.
It also has the front window. On a Mac with a display, a first display goes out only with a known window. A display with no window is always on its way out there. On a Mac with no display, no failure of a window ends the Vetro Display.
