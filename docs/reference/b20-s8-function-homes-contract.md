# B20/S8 Function Homes Contract

This document gives the one place of each function on the phone (`#262`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decision D8.

## Rules

- A home is the one control that starts a function or changes its value.
- A link, a status, a search row, a next step on a problem and a step of the pairing are not homes.
- A function of the open Session is in Controls, Windows or This Mac. Zoom is on its own pill, because it needs a look at the picture. A function of one Mac is in Mac Details. A function of this device is in Settings.
- `WorkspacePage` names the pages that open over the first screen and over a Session (`apps/ClientApple/State/WorkspacePage.swift`). One value opens each page, so two pages never show at the same time.

## Homes on the phone

| Function | Home |
|---|---|
| Pointer, Touch, Split View, Keyboard, Commands, End Session | Controls |
| Device Keyboard | Controls and the round button beside the V button when a keyboard is open |
| Keep as Key | Commands |
| Zoom | The zoom pill beside the V button (`b20-s1-screen-models-contract.md`) |
| Edit Shortcut Bar, New Shortcut, Remove Key, Reset Keys | The last item of the Shortcut Bar |
| Fit to iPhone or Fit to iPad (the Vetro Display) | Windows, the first card. One offer beside the V button also starts it (`b20-s2-device-display-contract.md`) |
| Text Size, Arrange Windows, Displays, Tell Me When It Is Done, Only This Display, Black Screens | Windows |
| Mac Sound, Copy From Mac, Shortcut Bar | This Mac, one switch each |
| Gamepad | This Mac, one tile. A controller that connects gets one offer |
| Draw With Pencil | This Mac on an iPad, one tile. A Pencil that touches the picture gets one offer |
| Simulator Fingers | This Mac, a tile that shows only with the iPhone Simulator in front |
| Paste to Mac, Send File, Send Photos | This Mac |
| Tracking Speed | This Mac. The tile opens a card over the trackpad |
| Mac Resources, Free Up Space, Remove App, Update Vetro on this Mac | This Mac, the page Care |
| Open Apps, Quit App | Mac Resources |
| Lock Mac, Sleep Mac | This Mac |
| Dictation, the change of its language | The Mac keyboard. While no keyboard shows, a row in Controls also starts Dictation |
| Unlock Mac | The panel of a locked Mac, in the place of the controls. The panel also has End Session |
| Answer a request of the Mac | The message in the Session and in each open page |
| Find This on the Screen (Ask) | Commands, below the matches |
| Press a button of a followed window | The message in the Session and in each open page |
| Connect | First screen, the row of the Mac |
| Switch Mac | This Mac, one closed row at the top that opens the list |
| Pairing | First screen, Add Mac. With no Mac, Scan the Code |
| Connection Check | Mac Details, the button Check Again in Ways to the Mac |
| Cloudflare Sign-In | Mac Details, the row below Cloudflare in Ways to the Mac |
| Wake Mac (only in a build that can wake a Mac) | Mac Details |
| Mac Icon, Group of This Mac, When This Mac Opens, Remove Mac | Mac Details |
| Use Tailscale, Tailscale Account, Device Name | Settings, Tailscale |
| Device Groups | Settings, Device Groups |
| Appearance | Settings, the row Appearance |
| What Opens First | Settings, When Vetro Opens |
| Pointer or Touch, View | Settings, When Vetro Opens, Start the Same Way |
| Arrange Keys, Gestures, Automatic Keyboard | Settings, Keyboard & Trackpad |
| Left-Handed Controls, Key Feedback, Dictation Languages | Settings, Keyboard & Trackpad |
| Alerts From Your Macs (only in a build with alerts) | Settings, Alerts From Your Macs |
| Privacy, App Lock | Settings, Privacy |
| Vetro Plan, Legal | Settings, Plan |
| Restore Purchases | The payment page, which Settings, Plan opens |
| Get Help | Settings, Help |
| Input Check, Record Timing | Settings, Help, Diagnostics |
| Licenses | Settings, About |

Add a row to this table for each new function.

Security also shows the Privacy Policy link, because `docs/reference/b06-s3-legal-links-contract.md` asks for it there.

## This Mac

- Each switch has one sentence that says what it does (`FunctionSwitch` in `apps/ClientApple/UI/Functions/FunctionRows.swift`).
- Mac Details and Settings open from this panel. The panel closes first, and the Session stays.
- End Session is the last row of Controls and not in This Mac. So This Mac has no bar at its lower edge.
- At the standard text size, the page fits an iPhone of 402 x 874 points with no scroll. This holds for one Mac and for more Macs.
- The tile Care opens the page Care in the same sheet, with a Back button (`MacCarePage`). Each row there has its sentence, or its reason and its next step. A search for one of its functions opens this page.
- The card has only the three settings that a person changes and then stays on the page: Mac Sound, Copy From Mac and Shortcut Bar.
- A mode is a tile: Gamepad, Draw With Pencil and Simulator Fingers. A tap turns it on or off and closes the page, because the person uses it on the picture. The badge on the picture ends it too.
- A tile of a mode that is on is filled and has a check mark, so it does not need a color. VoiceOver says that it is selected. A mode that cannot work stays off with its reason below the tiles, and a mode that is on always goes off.
- A tile has no room for the sentence of its mode. So the first use shows the sentence one time (`b20-s7-practice-contract.md`), VoiceOver speaks it as the hint, and the search shows it.
- `MacTile` holds the one order of the tiles. It goes by how often a person needs a tile, and then by subject:
  1. Paste to Mac, Send Photos, Send File
  2. Lock Mac, Sleep Mac
  3. Tracking Speed, Gestures, Gamepad, Draw With Pencil, Simulator Fingers
  4. Care, Mac Details, Settings
- The tile Gestures is a link. Its home stays in Settings, and both open the same page.
- The groups have the names Send to Mac, Power, Control and More.
- A tile that this device or this Mac cannot have stays out. While a file is on its way, one tile cancels it in the place of Send File. The search has its own order.
- When the page is higher than the screen, its lower edge cuts a row and never lies between two rows (`PageCut`). The cut is at least a quarter of the row or 24 points inside it. So a person sees that more follows. The page can then open fully with its grabber.
- A message never makes the page lower.
- A search that opens the page at Simulator Fingers keeps its tile and its reason until the page closes.
- The tiles of one row have one height, and their symbols have one height. At the largest text, the close button stays in the top corner.
- While the screens of the Mac are black, one line says so. Its button Show Picture is a next step, and the switch in Windows stays the home.

## Mac Details

- The section Ways to the Mac shows Wi-Fi, Tailscale and Cloudflare in this order (`apps/ClientApple/UI/Macs/WaysSection.swift`). `MacWays` holds the rules (`apps/ClientApple/State/MacWays.swift`).
- One drawing and one sentence say if the Mac opens from here. The drawing shows the way of the open Session or the first way that answers.
- Each way has one state word, one line and at most one step. An answer wins over each state of Tailscale.
- The check starts when the page opens. It asks all addresses at the same time, and each row changes when its answer arrives.
- A Mac known as asleep gets no automatic check, because a check can wake it. Check Again asks it.
- Check Again is the home of Connection Check. The page has no second page for the check.
- A tap on a way opens its addresses in place. Each address shows its answer, the path of Tailscale and the day when the phone added it.
- Use This Way Now connects with the first address of the way that answers. It closes the page first, so the first screen shows the connection and its problems. It replaces the four route entries of the long-press menu.
- Cloudflare Sign-In and the page Use This Mac from Anywhere open inside the same sheet, with a Back button.
- The row Cloudflare Sign-In shows for each Mac with an own Cloudflare address. It says if this device is signed in to this address. With several addresses, it takes the first one that asks for a sign-in.

- Wake Mac is off for the Mac of the open Session. The row says that this Mac is awake.
- A build with no permission for multicast has no row, no search result and no text for Wake Mac in the app. With the permission, the row comes by itself.

## Tailscale during a Session

- Settings opens during a Session. When this Session uses Tailscale, Use Tailscale asks before it turns off, because the Session stops (`WorkspaceStore.changeRemoteAccess(to:)`).
- In such a Session, the device name stays. A new name starts the Tailnet Node again, and this stops the Session.

## Bar buttons and titles

- `KitBarButton` has one size at each text size, as the bars of iOS do. A long press shows its name in large text.
- The title of a sheet can use two lines, so the largest text size cuts no title.
- At the accessibility text sizes, a row puts its symbol and its control above the text. The text then has the full width.
- A page with a system list, such as Device Groups, has the card width and the spacing of the other pages (`kitListPage`).

## Removed places

| Old place | Now |
|---|---|
| Settings, Macs | First screen and Mac Details |
| Settings, Cloudflare | Mac Details |
| Help and Checks menu | Settings and Mac Details |
| Long-press menu of a Mac | Mac Details |
| Input Check sheet and the counters in Keyboard & Trackpad | Settings, Help, Diagnostics |
| Settings, General | The row Appearance in Settings |
| Alerts From Your Macs in Privacy | Its own row in Settings |
| Sound and clipboard switches in General | This Mac |
| Send Clipboard in the Shortcut Bar | This Mac, with the name Paste to Mac |
| The saved state of Wake-on-LAN in Mac Details | The first screen gives the reason when a wake fails |

## Acceptance criteria

- Given a Session, then Settings and Mac Details open over it, the Session stays, and the Mac gets 0 keys [criterion:HOME-1].
- Given the smallest iPhone and the largest text size, then End Session shows in Controls with no scroll. It needs 2 taps [criterion:HOME-2].
- Given each switch and each mode of This Mac, then it changes one state, and 1 sentence says what it does [criterion:HOME-3].
- Given two Macs and a Session, then Mac Details shows and changes only its own Mac [criterion:HOME-4].
- Given the Device Groups page, then a person adds and deletes a group with no second sheet [criterion:HOME-5].
- Given a Session over Tailscale, then Use Tailscale asks before it turns off, and the device name stays [criterion:HOME-6].
- Given the largest text size, then a sheet shows its full title, and the words of a switch and a row stay whole [criterion:HOME-7].
- Given the full picture, when a person opens This Mac fully, then the page reaches the top and rests there [criterion:HOME-8].
- Given This Mac, then its tiles have the one order, and a mode shows with more than a color that it is on [criterion:HOME-9].
- Given an iPhone of 402 x 874 points at the standard text size, then This Mac shows each tile with no scroll. A page that is higher than the screen cuts a row at its lower edge [criterion:HOME-10].
- Given Mac Details, then 1 section shows the 3 ways in 1 order with a live state. A Mac known as asleep gets 0 checks until the person asks [criterion:HOME-11].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| HOME-1 | `settings-in-session` | `apps/ClientAppleTests/FunctionHomesTests.swift` |
| HOME-1 | `mac-panel-opens-homes` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| HOME-2 | `fan-end-visible` | `apps/ClientAppleTests/ToolFanTests.swift` |
| HOME-2 | `end-session-two-taps` | `apps/ClientAppleUITests/SessionPlacesUITests.swift` |
| HOME-7 | `mac-panel-form` | `apps/ClientAppleUITests/SessionPlacesUITests.swift` |
| HOME-8 | `mac-panel-over-full` | `apps/ClientAppleUITests/SessionPlacesUITests.swift` |
| HOME-9 | `mac-tiles-order`, `mac-tiles-shown`, `mac-tiles-blocked` | `apps/ClientAppleTests/MacTileTests.swift` |
| HOME-9 | `mac-tiles-page`, `mac-tiles-on`, `mac-care-page` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| HOME-10 | `page-cut` | `apps/ClientAppleTests/MacTileTests.swift` |
| HOME-10 | `mac-panel-cut`, `mac-panel-fits` | `apps/ClientAppleTests/MacPanelMessageTests.swift` |
| HOME-11 | `mac-ways-table`, `mac-ways-tailscale`, `mac-ways-answer-wins`, `mac-ways-several`, `mac-ways-sentence`, `mac-ways-awake`, `mac-ways-due` | `apps/ClientAppleTests/MacWaysTests.swift` |
| HOME-11 | `mac-ways-asleep`, `mac-ways-live`, `mac-ways-one-state`, `mac-ways-one-miss`, `mac-ways-old-network`, `mac-ways-use` | `apps/ClientAppleTests/MacWaysCheckTests.swift` |
| HOME-11 | `mac-ways-voice`, `mac-ways-voice-states` | `apps/ClientAppleUITests/MacWaysUITests.swift` |
| HOME-3 | `mac-panel-switches` | `apps/ClientAppleTests/FunctionHomesTests.swift` |
| HOME-3 | `switch-off-works` | `apps/ClientAppleTests/FunctionSwitchTests.swift` |
| HOME-4 | `mac-details-one-mac`, `wake-not-in-session`, `wake-not-in-build` | `apps/ClientAppleTests/FunctionHomesTests.swift` |
| HOME-5 | `device-groups-page` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| HOME-5 | `device-groups-spacing` | `apps/ClientAppleTests/KitListTests.swift` |
| HOME-6 | `remote-access-asks`, `device-name-waits` | `apps/ClientAppleTests/TailscaleSessionSettingsTests.swift` |
| HOME-7 | `sheet-title-fits`, `switch-words-whole`, `shortcut-editor-large-text`, `dictation-list-large-text` | `apps/ClientAppleTests/KitSheetTests.swift` |

`remote-access-asks` proves the decision. No test reads the question on the screen.

`VoiceOverUITests` reads the first screen, This Mac, Mac Details and Device Groups. `MacWaysUITests` reads the ways to a Mac.

## Limits

- `docs/reference/b20-s9-function-search-contract.md` holds the list in the code and the test that fails for a second home.
- The website still names the old places. `apps/website/src/lib/guides.ts`, `workspace-guides.ts` and `guide-screens.ts` need new texts and pictures with the release of this version.
- The privacy policy names Add Mac, Enter Details Instead, Cloudflare Sign-In, Clear Saved Credentials and Remove Mac. The owner approves a change of these names first.
- No person walked the new places yet.
