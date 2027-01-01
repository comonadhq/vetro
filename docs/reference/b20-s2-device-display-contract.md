# B20/S2 Device Display Contract

This document gives the rules of the Vetro Display: its shape, its text size and the time when the phone asks for it (`#242`).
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
- When the person selects a display or a window first, the saved display does not come by itself in that Session.
- No automatic request goes out while the app is in the background or the Mac blocks input. A password field does not hold it.

## Choice

- The phone saves the choice for each Mac: on or off, and the text size. It saves "on" when the Mac shows the display, so a refused first try stays off.
- When the Mac answers that it cannot make the display, the choice goes off, and the next Session sends nothing.
- The next Session and the return after a lost link use the choice. It goes away with the Pairing.
- The first text size is Large on an iPhone and Standard on an iPad.

## Windows sheet

- The Windows tool opens one sheet with the windows, the displays, the switch and Text Size (`docs/reference/b20-s16-arrange-windows-contract.md`).
- The switch shows if the Mac has the display, also while a window or another display is on the screen.
- Text Size works while the Vetro Display is on the screen. At other times it is dim and gives the reason (`docs/reference/b20-s9-function-search-contract.md`). Each choice is a button of 76 points with a check mark, and VoiceOver reads its name and state.
- The list of displays always shows. A tap on a display ends Focus Window.
- When the switch goes off while a window or another display is on the screen, that picture stays.

## Mac side

- A change of the displays waits while a request is open. The Host runs one check after the answer.
- When a window closes while a request is open, the request gets its answer first. Then the Host shows a display only when no picture is left.
- The Host reads the list of displays and the click area first, and then decides with no wait between.
- When the active display has a new size or a new place, the Host starts the same picture again with a new click area.
- A new number of pixels also starts the picture of a Vetro Display again. After the start, the Host sends the present list of displays.
- Before the welcome, a display change waits. One check runs after the welcome.
- When a new size gives no picture, the Host tries one more time and then answers.
- Each start obeys a stop of the sharing. A stop that arrives during a start ends it. Only a later choice of the phone starts a picture again.

## Limits

- Nobody measured the time of a change on a real Mac and a real phone yet. The tests prove the 300 ms wait and the order, not the 2 seconds.
- macOS decides where the windows go after a new size. The Host moves only the windows of an active One or Two.
- An iPhone in portrait in Split shows 13-point text at 8.1 points at Large, because a Mac display needs 640 points.
- `docs/reference/b20-s5-only-this-display-contract.md` holds the layout with only the Vetro Display. It is off until a report from a real Mac passes.

## Acceptance criteria

- Given a device and a view, then the Mac display fills the region with a rest of 0.5 percent or less [criterion:DISP-SHAPE-1].
- Given an iPhone in landscape, then Large shows 13-point Mac text at 10 points or more, and the picture is sharp [criterion:DISP-TEXT-1].
- Given changes of the region, then one request goes out, and a refused size does not go out again [criterion:DISP-ONE-1].
- Given a window, another display, a blocked Mac, a locked item or the background, then no automatic request goes out [criterion:DISP-AWAY-1].
- Given a choice for one Mac, then the next Session with that Mac asks for the same display one time [criterion:DISP-KEEP-1].
- Given a display change on the Mac, then an open request keeps its answer and clicks go to the right place [criterion:DISP-MAC-1].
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
| DISP-MAC-1 | `host-display-set-waits`, `host-display-set-late`, `host-display-set-area`, `host-display-set-welcome`, `host-display-set-list` | `apps/HostMacTests/HostDisplaySetTests.swift` |
| DISP-MAC-1 | `host-vetro-window-closes`, `host-vetro-window-start`, `host-vetro-window-gone` | `apps/HostMacTests/HostVetroDisplayTests.swift` |
| DISP-STOP-1 | `host-display-set-stop` | `apps/HostMacTests/HostDisplaySetTests.swift` |
| DISP-STOP-1 | `host-vetro-stop`, `host-vetro-stop-window`, `host-vetro-stop-look` | `apps/HostMacTests/HostVetroDisplayTests.swift` |

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Turn on Vetro Display on an iPad in Full. | The Mac picture has no band. |
| 2 | Turn on Vetro Display on an iPhone in landscape and select each text size. | At Large, a person reads the menu bar with no zoom. The Apple menu is not behind a corner. |
| 3 | Rotate the phone 5 times. | Each new shape comes in 2 seconds, and the windows stay on the display. |
| 4 | Select a window, then rotate. | The window stays on the screen. |
| 5 | End the Session and connect again. | The same display comes back. |
| 6 | Unplug a display of the Mac during a Session. | Clicks go to the right place. |

## Formal model

`formal/DeviceDisplay.tla` has the timer, the open request, the answer, a display change and a stop at the Mac.
