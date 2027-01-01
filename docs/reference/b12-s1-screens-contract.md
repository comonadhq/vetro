# B12/S1 and B12/S2 Screens Contract

This document maps each B12/S1 and B12/S2 screen to its reference key.
It gives the facts of the B12/S1 and B12/S2 code, each with its file.
It maps the criteria of B12/S1 and B12/S2 to automated controls.
The plan `docs/plans/vetro-v1/B12.md` records the decisions D1 to D22.

## Reference keys

The references are input only. This document uses a neutral key for each reference, and it names no source app, site or account.

| Key | What the reference shows |
|---|---|
| P1 | A phone Settings sheet. Grouped rounded cards. Each row has a colored glyph tile, a title, a value and a chevron. A round close button sits in the bar. |
| P2 | A phone page of paired computers. One card of rows. Each row has a device glyph, a name, an address, a status word and an info button. |
| P3 | A phone network page. A signed-in card, a toggle with a subtitle, single rows with a footnote and a card of value rows. |
| P5 | A phone edit sheet. Round close and confirm buttons, one subtitle line, a field card and a reach card with a check badge. |
| M1 | A Mac pair sheet over a settings window. A header glyph, a title, one instruction line, a QR code on a white tile with a mark in the center, the device name, the address and Done. |
| M2 | A Mac settings window. A sidebar with search, a status row and pane rows with glyph tiles. The detail has a status card, an address row with Copy and Pair, and a network card. |
| M3 | A Mac General pane. An update card with Check Now, a channel picker and a launch group. |
| W1 | A phone workspace. The Mac screen on top and a deck below it, with a bar row and a full Mac keyboard. |
| W2 | The same deck with a dark trackpad panel and a ring at the touch point. |
| W3 | A foldable phone in tabletop pose. The Mac screen fills the top half, and the bar sits at the bottom edge. |
| W4 | An iPad with a hardware keyboard. The Mac screen fills the window, with a floating More control. |

## Screen map

`scripts/export-screens.sh all` writes a light and a dark PNG of each of these screens under `.build/screens/<app>/`.

| App | Screen | Reference | Target |
|---|---|---|---|
| Client | `workspace-split` | W2 | The Mac picture at full width, the Mac keyboard and a dark trackpad with still, weak dots and a reactive dot matrix under each touch. |
| Client | `workspace-split-trackpad` | W1 | The Mac picture and a large trackpad, with the keyboard hidden. |
| Client | `workspace-split-touch`, `workspace-split-touch-keyboard` | `#198` | Split View with direct touch and no arrow, without and with the keyboard. The store pictures use them. |
| Client | `workspace-function-keys` | W1 | The same keyboard with the `fn` layer: F1 to F12, marks, system and media keys. |
| Client | `workspace-space-click` | W1 | One finger moves the pointer, and the Space key is orange and shows Click. |
| Client | `workspace-tabletop` | W3 | The keyboard in the bottom half, and the bar at the bottom edge. |
| Client | `workspace-full-touch` | W4 | The Mac picture on the whole screen with direct touch and one floating button. |
| Client | `surface-notice` | W1 | The surface notice as rounded glass with a glyph, as many lines as the text needs and one action. |
| Client | `workspace-blocked` | W1 | With an older Mac app: the banner names an open password field and the next step, and the button has an orange mark. |
| Client | `workspace-password` | `S8` | A password field with a present Mac app: the password bar above the keyboard of the phone, and no block. |
| Client | `mac-prompt` | `S8` | A password question of macOS: the high password bar with the button Mac Password. |
| Client | `workspace-simulator` | `#163` | The badge of Simulator Fingers over the Mac picture. |
| Client | `workspace-fan` | W1 | The V menu: two choices, the switch Keyboard, three pages and End Session. |
| Client | `workspace-practice-bigger` | `SE-6` | The practice step for a bigger picture, with the blue edge of the picture. |
| Client | `workspace-pencil-offer` | `SE-15` | The offer to draw, after a Pencil touched the picture. |
| Client | `clipboard-ready` | `SE-10` | The message after Paste to Mac, with the button Paste. |
| Client | `workspace-commands-empty` | `SE-8` | Commands with no kept and no recent command, with the keyboard open. |
| Client | `workspace-command-sent` | `SE-8` | The message with the name of the command that ran. |
| Client | `workspace-gamepad` | `#247` | The gamepad on the Mac picture. Upright, the picture is above it. The V button is the only control of Vetro. |
| Client | `workspace-gamepad-fan` | `#247` | The list of the V button in the form, with Leave Gamepad first. |
| Client | `workspace-gamepad-places` | `#247` | The controls while a person moves them. |
| Client | `workspace-gamepad-settings` | `#247` | The keys, the speed and the tilt of the gamepad. |
| Client | `workspace-pencil` | `#165` | The badge of Draw With Pencil over the Mac picture. |
| Client | `workspace-mac-care` | P1 | The page Care in This Mac, with 4 rows and a Back button. |
| Client | `workspace-mac-panel-simulator` | `#163` | This Mac with a mode that is on: a filled tile with a check mark. |
| Client | `workspace-locked` | `#238` | The panel names a locked Mac and the setting Unlock With iPhone. |
| Client | `workspace-locked-ready`, `workspace-locked-missed` | `SE-2`, `TR-11` | The panel with the button Unlock, before and after a failed unlock. An iPad says that the unlock needs an iPhone. |
| Client | `workspace-view-only`, `workspace-stopped`, `workspace-no-screen-access` | `SE-2` | The panel in View-Only, after a stop of the sharing and without Screen Recording. |
| Client | `workspace-fan-blocked` | `SE-2` | The open V menu with the reason and the next step in its first row. |
| Client | `approval-mac-prompt` | `TR-11` | A permission question of macOS with its two answers, 44 points high. |
| Client | `pair-mac` | P5, M1 | The scanner fills the sheet, with a rounded viewfinder and "Enter Details Instead". |
| Client | `pair-mac-found`, `pair-mac-digits`, `pair-mac-paired` | `PF-11` | The square after a read code: the name of the Mac, its 6 digits and the end. |
| Client | `pair-mac-camera-off`, `pair-mac-no-camera` | `PF-7` | The square with no camera, with one button that helps. |
| Client | `pair-mac-manual` | P5 | The page for a pasted link, with the typed values in a closed group. |
| Client | `tailnet-sign-in` | P5, `PF-9` | The sheet asks the Mac by itself and names the one click there. |
| Client | `tailnet-signed-in` | `RE-11` | The end of the sign-in for a ready way. |
| Client | `away-access`, `away-access-here` | `PF-1` | The page with both ways, away from the Mac and at the Mac. |
| Client | `display-focus` | P1, P3 | Windows with the fit on: Text Size, the pictures of the windows, the list and the displays. |
| Client | `display-focus-off` | `SE-7` | Windows with the fit off. The switch is first, and Text Size is dim with no sizes. |
| Client | `cloudflare-access` | P3 | Grouped cards with short titles and footnotes. |
| Client | `privacy-lock` | P1 | The blurred screen with a small card: one title, one line and one button. |
| Client | `settings` | P1 | Grouped Settings cards with glyph tiles, values, and close button. |
| Client | `settings-alerts` | `PF-14` | The alerts page with its switch off. |
| Client | `settings-alerts-on` | `PF-14` | The alerts page with the step on the Mac. |
| Client | `settings-help` | `UT-3` | The Help page with a Connection Check for each Mac, Get Help and Diagnostics. |
| Client | `settings-start` | P1 | The Start page with the Mac that opens first. |
| Client | `settings-start-screen` | `UT-14` | The page Start the Same Way with Pointer or Touch and View. |
| Client | `settings-keyboard-trackpad` | P3 | The Keyboard and Trackpad page with Arrange Keys and Gestures. |
| Client | `settings-privacy` | P1 | The Privacy page with the three levels. |
| Client | `settings-plan` | P1 | The Plan page with the current plan, See Prices and the legal links. |
| Client | `settings-diagnostics` | P3 | The Diagnostics page with build mode, protocol, session, Input Check and video decoder rows. |
| Client | `settings-about` | P1 | The About page with version, build mode and open-source licenses, with 0 web addresses. |
| Client | `settings-device-groups` | `#262` | The Device Groups page with each group, its count of Macs and an Add row. |
| Client | `mac-details` | P5 | The Mac details sheet with the ways to the Mac, Mac Icon, group and Remove Mac. This device is signed out of Tailscale and Cloudflare. |
| Client | `mac-ways-asleep` | `RE-5` | The same sheet for a Mac known as asleep. No check runs until the person asks. |
| Client | `mac-ways-away` | `RE-5` | The same sheet on cellular. Tailscale answers, and Wi-Fi says Away from its Wi-Fi. |
| Client | `tailscale-page` | P3 | The Tailscale page with signed-in card, the switch Use Tailscale, device name, Connection, Paired Macs and Sign Out. |
| Client | `tailnet-join-card` | P5 | The reach cards for Sign In, account mismatch and Ready states. |
| Client | `upgrade` | P1, `#267` | The payment page with the 3 free days, both prices, the first payment date and one button. |
| Client | `upgrade-after-pairing` | `PF-2` | The page after a pairing: the Mac is paired, and its answer shows. |
| Client | `workspace-connecting-slow` | `PF-15` | A connection that takes 4 seconds asks if the Mac is awake. |
| Client | `upgrade-no-free-days` | `#267` | The same page for a person who used the free days. |
| Client | `upgrade-ended` | `#267` | The same page after the end of a plan, with its date. |
| Client | `upgrade-cancel` | `#267` | The page after a one-time purchase while a subscription still renews. |
| Client | `upgrade-payment-failed` | `#267` | The page while the App Store tries a failed payment again. |
| Client | `connection-check` | P5 | The Mac details sheet with an answer over each of the three ways. The name stays, because the website uses its picture. |
| Client | `lobby` | P2 | The lobby with Settings and Add Mac buttons and one card of Macs. |
| Client | `lobby-search`, `lobby-search-empty` | `#262` | The results of the search on the first screen, and the card for no result. |
| Client | `lobby-narrow` | `#262` | The first screen of an iPad in a narrow window. |
| Client | `workspace-full-display` | `#262` | An upright phone with the full picture of the Vetro Display. Only the Mac shows. |
| Client | `workspace-full-display-keyboard` | none | The same picture with the Mac keys. It sits above the keys, because it leaves no room for a trackpad. |
| Client | `workspace-zoomed` | none | The Mac picture at 2x with the Mac keys. The picture is higher, and the zoom pill shows 2x. |
| Client | `workspace-zoomed-trackpad` | none | The Mac picture at 2x with no keyboard. It ends at the middle of the screen. |
| Client | `workspace-fit-offer` | `SE-1` | An upright phone in Split with the pill Fit to iPhone beside the zoom pill. |
| Client | `workspace-fitting` | `SE-1` | The same pill while the Mac makes the display. |
| Client | `workspace-fitted` | `SE-1` | The fitted Mac picture in Full, with the message and Undo. |
| Client | `workspace-trackpad-word` | none | The trackpad at rest, with its still dots and the word Trackpad. |
| Client | `lobby-checking` | `#240` | Two paired Macs wait for Tailscale. Each row keeps its name and state. |
| Client | `lobby-home` | `#262` | The first screen for the store pictures, with the local network only. |
| Client | `free-up-space-home` | `#262` | Free Up Space for a person with no developer tools. |
| Client | `mac-status-home` | `#262` | One medium and one small status widget of a Mac with no battery. |
| Client | `lobby-found` | `#241` | The first screen with a Mac that the Client finds on the network. |
| Client | `lobby-asleep` | `#238` | The first screen after the Mac went to sleep, with Wake Mac. |
| Client | `lobby-asleep-no-wake` | none | The same screen in a build that cannot wake a Mac, with the key to press and Connect Again. |
| Client | `lobby-trying` | none | The list during a try of a sleeping Mac, with Connecting and Cancel in its card. |
| Client | `lobby-pair-again` | none | The card of a Mac that does not know this device, with Scan the Code. |
| Client | `lobby-tailscale-off` | none | The card of a silent Mac while Tailscale is off on this device, with Turn On. |
| Client | `lobby-no-network` | `#238` | The first screen after all reconnect tries failed, with Connect Again. |
| Client | `lobby-waiting` | `#238` | The first screen while this device has no network. |
| Client | `lobby-reconnecting` | `#238` | The first screen while the phone connects again, after Show My Macs. |
| Client | `workspace-held` | none | The blurred last screen while Vetro looks for the Mac again. |
| Client | `workspace-held-long` | none | The same page after 10 seconds. |
| Client | `workspace-held-offline` | none | The same page while this device has no network. |
| Client | `workspace-held-plain` | none | The same page with the plain cover of Strict. |
| Client | `notifications` | none | The list of notifications with two rows that wait, one Session, one answer and one request with no result. |
| Client | `lobby-empty` | P2 | The first screen with two steps and the Scan the Code button. |
| Client | `sample-mac`, `sample-notice` | `AR-1` | The sample Mac with its badge and a practice card, and the line about a thing that needs a real Mac. |
| Client | `sample-own-mac` | `AR-1` | The page that names the functions of a real Mac, with one button for the setup. |
| Client | `lobby-after-sample` | `AR-1` | The first screen after the sample, with its own headline. |
| Client | `lobby-sent` | `PF-8` | The first screen after Send to Mac, while iOS asks for the network. |
| Client | `lobby-same-wifi` | `PF-1` | A Mac with only a local address: the quiet line and the one offer of the device. |
| Client | `lobby-away`, `lobby-back` | `PF-4` | The card away from the Wi-Fi of the Mac, and the reminder back at the Mac. |
| Client | `lobby-network-off` | `PF-6` | The first screen after a refusal of Local Network. |
| Client | `workspace-ipad-keyboard` | W4 | The full-screen iPad workspace with a hardware keyboard, hidden deck and floating More button. |
| Client | `kit-steps` | S3 | The shared plate with 3 numbered steps, and the 7 text roles. |
| Client | `kit-ways` | S3 | The shared drawing for Wi-Fi, Tailscale and Cloudflare in different states. |
| Client | `kit-moment` | S3 | The shared success moment at its end. |
| Host | `kit-steps`, `kit-ways`, `kit-moment` | S3 | The same 3 pages as on the Client. |
| Host | `remote-access` | M2 | The Remote Access pane with the sharing card, one drawing and the three ways to this Mac. |
| Host | `remote-access-signed-out` | M2 | The same pane before sign-in, with Sign In to Tailscale. |
| Host | `remote-access-expiring` | M2 | The same pane with a sign-in that ends in 3 days. |
| Host | `remote-access-cloudflare` | M2 | The same pane with a tunnel address, and the offer to keep the Mac awake. |
| Host | `cloudflare-setup` | M2 | The sheet with the three ways to a web address. |
| Host | `pair-device` | M1 | The Pair Device sheet with the QR on a white tile with the Vetro mark. |
| Host | `pair-device-manual` | M1 | The same sheet with the pairing link, and the details to type behind Type It Instead. |
| Host | `pair-device-approval` | `#241` | The same sheet with the question of an approval and no code. |
| Host | `pair-device-permission` | `#241` | The same sheet with the line for a missing permission above the whole code. |
| Host | `pair-device-done` | `#241` | The same sheet after a pairing, with the practice text. |
| Host | `pair-device-busy` | `#241` | The same sheet during a Session, with End Session and no code. |
| Host | `sign-in-approval` | M1 | The sign-in approval panel with a header glyph, a title, one line and 2 buttons. |
| Host | `general` | M3 | The General pane with the update card, the channel picker and Start With the Mac. |
| Host | `devices` | P2, M2 | The Devices pane. Each paired device has one plain state line and Remove. |
| Host | `ask`, `ask-off` | `UT-5` | The Ask pane with its five rows and Advanced, with Ask on and off. |
| Host | `ask-sheet` | `UT-4` | The page with the nine facts before Turn On. |
| Host | `ask-microphone`, `ask-skipped-apps` | `UT-5` | The two small pages of the Ask pane, which the Ask bar also opens. |
| Host | `ask-advanced`, `ask-advanced-voice`, `ask-advanced-highlight`, `ask-advanced-tools`, `ask-advanced-skills`, `ask-advanced-history` | `UT-5`, `VI-14` | The six pages of Advanced, with the cards of the other panes. |
| Host | `approvals-alerts-on` | `UT-1` | The Approvals pane with alerts on, which names the switch on the phone. |
| Host | `biometric-reconfirm` | `TR-10` | The window that asks the owner to trust the Face ID or Touch ID of a phone. |
| Host | `approvals` | `UT-12` | The Approvals pane with Unlock and Passwords as its second card. |
| Host | `permissions` | M2, `UT-12` | The Permissions pane with the time of the last screen check, Check Now and the two optional rows. |
| Host | `permissions-screen-refused` | M2 | The same pane after macOS got no Allow, with Ask Again. |
| Host | `permissions-some-apps` | M2 | The same pane when macOS lets Vetro control only some apps. |
| Host | `setup` | S5 | The setup window with its rail of 3 steps, at the request for the screen. |
| Host | `setup-move` | S5 | The page for an app outside Applications. |
| Host | `setup-screen-waiting`, `setup-screen-restart` | S5 | The screen step while System Settings is open, and with the restart that macOS wants. |
| Host | `setup-screen-check`, `setup-screen-refused` | S5 | The last picture check of the screen step, and its page after a refusal. |
| Host | `setup-control`, `setup-control-waiting`, `setup-control-some-apps` | S5 | The control step before the click, while macOS waits, and with only some apps. |
| Host | `setup-code-ask`, `setup-code`, `setup-code-skipped`, `setup-code-refused` | S5 | The words before the code, the code, the code after a skip, and the code with no local network. |
| Host | `setup-try-it` | S5 | The practice text of the first Session. |
| Host | `setup-ways`, `setup-ways-ready` | S5, S6 | At home and away, before and after the sign-in to Tailscale. |
| Host | `menu-bar` | M2 | The menu bar panel with View-Only on. |
| Host | `menu-bar-ready` | `#261` | The menu bar panel when a phone can connect. |
| Host | `menu-bar-off` | `#261` | The menu bar panel after Stop Sharing. |
| Host | `menu-bar-no-device` | `#261` | The menu bar panel with no paired phone. |
| Host | `menu-bar-setup` | S5 | The menu bar panel during the setup, with Continue Setup and the name of the step. |
| Host | `menu-bar-lost-sign-in` | S5 | The menu bar panel after the Tailscale sign-in ended. |
| Host | `menu-bar-sharing` | M2 | The menu bar panel during a Session. |

## Client kit and gallery

- `KitPalette.standard` holds the canvas, card, divider and text tokens for light and dark, for the Client and the Host (`apps/Shared/KitPalette.swift`). The values are the table in `docs/brand.md`.
- `KitContrast.failures(in:)` lists each text token on each of its surfaces below 4.5:1, in each appearance (`apps/Shared/KitContrast.swift`).
- The accent color of the Client is `textAction`, because the system draws words with it. The accent color of the Host is the Cobalt fill, because the system puts white words on it.
- The launch screen of the Client has the canvas color.
- `apps/Shared/Kit/` holds the parts that both apps draw in the same way. `KitStepRow` is one numbered step with the states next, now and done. `KitPlate` is a card for steps, with the edge light at its top. `KitType` has 7 text roles, `KitMotion` has 3 times, and `KitRadius` has the corner sizes.
- `VetroPrismEdge` draws the edge light of `docs/brand.md`. Its light is only on the plate, on the QR tile, on the phone of `WayDiagram` and in the success moment. With no glass, it has the divider color.
- `VetroMoment` closes the two panes into the V one time. With Reduce Motion, it shows the closed V at once.
- `kitWindow` gives each sheet of the Host the canvas color, one inset and the tint of the Settings window (`apps/HostMac/UI/Kit/KitCard.swift`). The floating Ask panel keeps its card color.
- SwiftLint refuses a color of the system and a literal corner size in both apps (`.swiftlint.yml`). The keys of the keyboard and the gamepad keep their own sizes.
- `MacWay` gives each way its name, line and symbol (`apps/Shared/MacWay.swift`, `CONTEXT.md`). `WayDiagram` draws the way from the Mac at the left to the phone at the right (`apps/Shared/Optics/WayDiagram.swift`).
- The payment page does not use the text roles, because its prices are the largest texts (`docs/reference/b11-s3-payment-page-contract.md`).
- `KitSheet`, `KitScrollPage`, `KitSection`, `KitRow`, `KitFieldRow`, `KitActionRow` and `KitPrimaryButton` give each sheet a round close button, grouped cards and footnotes (`apps/ClientApple/UI/Kit/KitSheet.swift`).
- In DEBUG builds, `--vetro-ui-test-screen <name>` opens one screen of `ClientScreen` in the gallery (`apps/ClientApple/VetroClientApp.swift`, `apps/ClientApple/ScreenFixtures/`). A Release build holds 0 copies of that argument.
- `ScreenGalleryUITests` saves a light and a dark screenshot of each requested Client screen (`apps/ClientAppleUITests/ScreenGalleryUITests.swift`).
- `HostScreenGalleryTests` renders each requested Host screen in `VetroHostTests` (`apps/HostMacTests/HostScreenGalleryTests.swift`, `apps/HostMacTests/ScreenFixtures/`).
- `scripts/export-screens.sh` runs the Client screens on `iPhone 18 Pro` and on the first iPad of iOS 27.3, in simulators that it creates and removes. It exits 1 for an unknown screen and for a PNG under 1 KB. Each simulator shows Friday, 9:41 and a full battery. The sample Mac and the sample widgets show the same time.
- `SampleDesktop` draws the Mac picture of each Session screen (`apps/ClientApple/Sample/SampleDesktop.swift`). It also gives the place of a task and of Share, so the frame of Ask stands around the control that it names. `SampleScenes` draws a walk to a lighthouse for the gamepad and a drawing for the Pencil. Both are our own drawings. A name with `@black` or `@white` shows a plain picture in its place. So another tool can put its own Mac picture below the controls.
- Next to each Client PNG, a JSON file gives the place of each named element as a part of the screen.
- `VETRO_SCREENS_ROOT` sets the output folder. `VETRO_IPAD_TYPE_NAME` selects the iPad, and `VETRO_IPAD_TURNED` turns it. `VETRO_READY_BUILD` names the derived data of a finished Client build. The script then does not build the Client. `VETRO_DUO_SIMULATOR` names an open iPhone Duo for its pictures too.

## Workspace deck and keyboard

- `docs/reference/b20-s1-screen-models-contract.md` gives the facts of the Session screen. It replaces the deck bar and the status pill of this contract.
- The bar keeps its first slot for the shortcut bar. Each offered action shows one time, in the bar or in More.
- When the bar is too narrow, Hide Keyboard or Hide Trackpad moves to More first, then Display and Focus, then the input switch. Zoom moves last, because only its bar control zooms with a drag.
- In the tabletop pose, the bar sits below the input. In each other pose, it sits above the input.
- `docs/reference/b20-s1-screen-models-contract.md` gives the keys, the `fn` layer and the arrangements of the keyboard. It replaces the function rows and the symbol pages of this contract.
- `TrackpadSurfaceView` renders a reactive dot matrix on a dark rounded panel through `TrackpadDotField` and `TrackpadDotFieldRenderer` (`apps/ClientApple/UI/TrackpadSurfaceView.swift`).
- At rest, the panel shows still dots with 8 to 18 percent of white (`TrackpadRest` in `apps/ClientApple/UI/TrackpadRest.swift`). They are one layer that never moves, so they cost no frame. They go away while the Mac refuses input.

## Client sheets and banners

- Pair Mac opens on the scanner. "Enter Details Instead" opens the manual page (`apps/ClientApple/UI/PairingSheetView.swift`).
- `CameraAccess` gives the state of the camera, and `PairingScannerView` gives the text and the button for a camera that is off or missing (`apps/ClientApple/UI/PairingScannerView.swift`).
- The tailnet sign-in, Windows and Cloudflare Sign-In sheets use the kit cards (`apps/ClientApple/UI/`).
- `PrivacyLockOverlayView` shows the blurred screen. After a failed check, a small card has one title, one line and one button (`apps/ClientApple/UI/PrivacyLockOverlayView.swift`). The Vetro mark shows only at a cold launch, when there is no screen to blur.
- Each message in the Session is a `KitBanner`: rounded glass, all lines of its text and buttons of 44 points. Only the live text of a dictation stops at 2 lines (`apps/ClientApple/UI/Kit/KitBanner.swift`).
- A reconnection keeps the blurred last screen with one card (`apps/ClientApple/UI/HeldMacView.swift`). After Show My Macs, the first screen has its card, so nothing covers Settings and Add Mac (`apps/ClientApple/UI/ReconnectionCardView.swift`).

## Client Settings, lobby, iPad full-screen pose and biometry (B12/S2)

- `SettingsIndex.rows` holds the rows of Settings (`apps/ClientApple/UI/Settings/SettingsIndex.swift`). Device Groups shows with 2 Macs or a group. Alerts show only in a build with alerts.
- `SettingsSheetView` shows them in 3 groups with a title: Your Macs, This iPhone and Vetro (`apps/ClientApple/UI/Settings/SettingsSheetView.swift`). `docs/reference/b20-s9-function-search-contract.md` holds the search.
- `ClientAppearancePreference` stores System, Light or Dark and applies it at app launch (`apps/ClientApple/VetroClientApp.swift`).
- `AboutSettingsContent` holds the version, build mode and open-source licenses, with 0 web addresses (`apps/ClientApple/UI/Settings/AboutSettingsView.swift`).
- `docs/reference/b20-s8-function-homes-contract.md` gives the place of each function. It replaces the Macs page and the Cloudflare page of this contract.
- `MacDetailsSections` shows the ways to the Mac (`WaysSection`), Mac Icon, group picker and confirmation-gated removal (`apps/ClientApple/UI/Macs/`).
- `TailnetPageView`, `TailnetJoinCardView` and `PersonalUpgradeSheetView` use the grouped kit cards and system glyphs (`apps/ClientApple/UI/`).
- `WorkspaceLobbyView` shows Settings and Add Mac buttons, one card for each Mac and the found Macs. `docs/reference/b20-s10-first-screen-macs-contract.md` gives the state of a Mac. With no paired Mac, it shows two steps and Scan the Code (`apps/ClientApple/UI/WorkspaceLobbyView.swift`). `docs/reference/b20-s15-ipad-first-screen-contract.md` gives the two columns of an iPad.
- `RemoteAccessSection.swift` is deleted, and `WorkspaceRootView` presents Settings and Mac Details sheets cleanly (`apps/ClientApple/UI/WorkspaceRootView.swift`).
- `FoldGeometryAdapter` resolves `.fullScreen` on an iPad with a hardware keyboard or pointer, so the video fills the safe area (`apps/ClientApple/Layout/FoldGeometryAdapter.swift`).
- `HardwareInputObserverModifier` tracks connected keyboards and pointers, and `WorkspaceRootView` keeps `More` on screen in a dark overlay bar (`apps/ClientApple/Layout/WorkspaceLayoutObservers.swift`).
- `biometryPresentation(_:)` maps `LAContextBiometryType` to Face ID, Touch ID, Optic ID or App Lock labels and glyphs (`apps/ClientApple/Security/BiometryPresentation.swift`).
- `FaceIDLockController` and `PrivacyLockOverlayView` read `lockPresentation` instead of fixed Face ID text (`apps/ClientApple/Security/FaceIDLockController.swift`).

## Host Settings window

- `HostSettingsPane.search(_:)` keeps each pane whose title holds the query and each function whose name or search word holds it. No match gives one empty line (`apps/HostMac/UI/Settings/HostSettingsPane.swift`).
- The setup has its own window. ADR 0035 gives its pages (`apps/HostMac/UI/Setup/HostSetupWindow.swift`, `docs/reference/mac-self-start-contract.md`).
- `HostSettingsRoute` holds the selected pane, the row to show and the Pair Device sheet state. The app, the menu bar panel and the window share one value (`apps/HostMac/UI/Settings/HostSettingsView.swift`).
- `RemoteAccessPane` holds the sharing card with View-Only and Stay Awake, and the group Ways to This Mac. The other Tailscale rows sit behind Tailscale Options, and Cloudflare has a sheet. `docs/reference/b20-s14-mac-homes-contract.md` gives the place of each function (`apps/HostMac/UI/Settings/RemoteAccessPane.swift`).
- `GeneralPane`, `DevicesPane` and `PermissionsPane` hold the update, launch, Pair Device, paired Client and permission rows (`apps/HostMac/UI/Settings/`).

## Pair Device sheet

- The Pair Device sheet sits on the Devices pane of the Settings window. The Devices pane and the menu bar panel open it (`apps/HostMac/UI/Settings/PairDeviceSheet.swift`).
- `PairingCodeTile` asks `QRCodeRenderer` for correction level H and draws the Vetro mark on a white tile (`apps/HostMac/UI/RemoteSetupComponents.swift`, `apps/HostMac/Pairing/QRCodeRenderer.swift`).
- `keepPairingOfferFresh` renews an expired QR code while the Host hosts, on the local network path and on the tailnet path. It renews a Manual Details key when the key expires, or when the Host denies its code or its Quick Tunnel pairing (`apps/HostMac/State/HostSessionController+RemoteSetup.swift`).
- No camera? shows Copy Pairing Link in place of the QR code. Type It Instead opens the manual details there.
- The setup shows the same code with the same steps (`apps/HostMac/UI/PairingCode.swift`).
- `docs/reference/b20-s3-first-run-contract.md` holds the permission line and the page after a pairing.

## Menu bar panel

- `HostMenuBarView` shows the status header with its step, the Session card, the actions and the footer (`apps/HostMac/UI/HostMenuBarView.swift`). A warning about Gesture Shortcuts and a waiting pairing come between them only when there is one.
- The header says in one line if a phone can connect, and gives one step when it cannot. The footer holds the version and Quit.
- Pair Device opens the Settings window at Devices with the Pair Device sheet. Settings opens the window at Remote Access.
- The Session card shows if View-Only is on, with a link to its row, and the screen summary. It changes no setting.
- `HostAppSettingsSectionView` is gone. The General pane holds its rows.

## Acceptance criteria

- Each text token on each of its surfaces has a contrast ratio of 4.5:1 or more in light and in dark. A text token set to its card color fails [criterion:KIT-1].
- The Client, the Host and the website have each color of the table in `docs/brand.md`, and no app has a second copy. The accent color and the launch color come from the same table. No text of the Host has a system color, and each of its sheets stands on the canvas [criterion:KIT-2].
- A step shows 01, 02, 03 and says "Step 2 of 3". A done step shows a check mark and says "done". The edge light has the 3 colors of the brand, and it is plain with no glass. Nothing moves with Reduce Motion [criterion:KIT-3].
- Copper is on each button that lets the Mac act or gives a right, and on no button that only goes to the next page. "Confirm on Mac" is Cobalt, because it gives no right to act. On the phone, each button for an answer has a target of 44 points [criterion:KIT-4].
- Both apps give the 3 ways in the same order, with the same names, lines and symbols. Each address belongs to 1 way [criterion:WAY-1].
- In the drawing, the Mac is at the left of the phone. Only the Wi-Fi house holds the phone. Only a broken way has a gap [criterion:WAY-2].
- The connecting page draws the way that the Client dials. On cellular, it never draws Wi-Fi for a Mac with a different way [criterion:WAY-3].
- An empty search lists Remote Access, Devices, Ask, Approvals, General and Permissions in that order. "updat" finds the two update functions first, then Advanced of Ask. "zzz" finds nothing and shows one empty line [criterion:PANES-1].
- 0 keys share a keycode outside the paired modifiers, and the 4 arrows send 0x7B to 0x7E [criterion:KEYS-1].
- A QR detector reads the same pairing URI from the rendered tile with the mark, in light and in dark. A blank tile decodes to nothing [criterion:QR-1].
- Settings has 3 groups with a title, and it shows a row only when the row can do something. Each page has a row or a page that leads to it. About holds 0 web addresses [criterion:SETTINGS-1].
- Face ID, Touch ID, Optic ID and no biometry map to their own label and glyph. The overlay and the messages read that function [criterion:BIOMETRY-1].
- The trackpad shows still dots at rest and none while the Mac refuses input. It lights a dot matrix under touches, pulls dots on springs, and fades to idle on lift. Its display link stops when idle or detached, and Reduced Motion clears displacement [criterion:TRACKPAD-DOTS-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| KIT-1 | `kit-text-contrast` | `apps/ClientAppleTests/ClientKitTokensTests.swift` | "Each text token reaches 4.5:1 on each of its surfaces in light and in dark" |
| KIT-1 | `kit-contrast-negative` | `apps/ClientAppleTests/ClientKitTokensTests.swift` | "A text token set to its card color fails on the card in light and in dark" |
| KIT-2 | `brand-tokens` | `apps/SharedTests/BrandTokensTests.swift` | "Each color of the app is the color of the brand table, and no row is missing" |
| KIT-2 | `brand-system-colors` | `apps/SharedTests/BrandTokensTests.swift` | "The system draws its own menus and buttons in the Cobalt of Vetro" |
| KIT-2 | `brand-launch-color` | `apps/SharedTests/BrandTokensTests.swift` | "The first moment of the app has the color of its first page" |
| KIT-2 | `host-palette-only` | `apps/HostMacTests/HostKitContrastTests.swift` | "Each text of the Mac app takes its color from the palette" |
| KIT-2 | `host-sheet-canvas` | `apps/HostMacTests/HostKitContrastTests.swift` | "Each sheet of the Mac app stands on the canvas of the app" |
| KIT-2 | `site-brand-tokens` | `apps/website/src/lib/brand-tokens.test.ts` | "the website has the colors of the brand table in light and in both dark blocks" |
| KIT-2 | `site-app-tokens` | `apps/website/src/lib/brand-tokens.test.ts` | "the shared palette of the apps has the colors of the brand table" |
| KIT-3 | `kit-step-place` | `apps/SharedTests/KitPartsTests.swift` | "A step has a number of two digits and says its place and its end" |
| KIT-3 | `kit-prism-edge` | `apps/SharedTests/KitPartsTests.swift` | "The edge has the three colors of the brand, and it is plain without glass" |
| KIT-3 | `kit-motion-scale` | `apps/SharedTests/KitPartsTests.swift` | "Motion has the two times of the brand, and nothing moves with Reduce Motion" |
| KIT-4 | `consent-buttons` | `apps/SharedTests/ConsentButtonTests.swift` | "Copper is on each button that lets the Mac act or gives a right" |
| KIT-4 | `navigation-buttons` | `apps/SharedTests/ConsentButtonTests.swift` | "A button that only goes to the next page has no Copper" |
| KIT-4 | `consent-buttons-count` | `apps/SharedTests/ConsentButtonTests.swift` | "A new Copper button gets its row in the table" |
| KIT-4 | `consent-button-target` | `apps/ClientAppleUITests/AnswerVoiceOverUITests.swift` | `testEachButtonThatLetsTheMacActHasItsTarget` |
| WAY-1 | `mac-way-table` | `apps/SharedTests/MacWayTests.swift` | "The three ways keep their order, names, lines and symbols on both apps" |
| WAY-1 | `mac-way-of-route` | `apps/SharedTests/MacWayTests.swift` | "Each address belongs to one way, and a Quick Tunnel is Cloudflare" |
| WAY-2 | `way-diagram-places` | `apps/SharedTests/MacWayTests.swift` | "The Mac is at the left, and only the Wi-Fi house holds the phone" |
| WAY-2 | `way-diagram-gap` | `apps/SharedTests/MacWayTests.swift` | "Only a broken way has a gap, and the gap is between the sign and the phone" |
| WAY-3 | `connecting-way` | `apps/ClientAppleTests/ConnectingWayTests.swift` | "The page draws the way that Vetro dials, also on cellular" |
| WAY-3 | `connecting-way-follows` | `apps/ClientAppleTests/FirstAnswerConnectionTests.swift` | "The connecting page follows each address that Vetro dials" |
| PANES-1 | `settings-pane-search` | `apps/HostMacTests/HostSettingsPaneTests.swift` | "The search keeps each pane and each function whose name holds the query" |
| KEYS-1 | `keyboard-unique-keycodes` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "Only the two Space keys of the halves send the same key" |
| KEYS-1 | `keyboard-arrow-keycodes` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "The arrows move the cursor, and with fn they move by page" |
| QR-1 | `pair-qr-decodes` | `apps/HostMacTests/PairDeviceQRTests.swift` | "A QR detector reads the pairing URI back from the tile with the Vetro mark" |
| QR-1 | `pair-qr-blank-tile` | `apps/HostMacTests/PairDeviceQRTests.swift` | "A blank tile with the Vetro mark decodes to nothing" |
| SETTINGS-1 | `settings-rows` | `apps/ClientAppleTests/SettingsIndexTests.swift` | "Settings shows a row only when the row can do something" |
| SETTINGS-1 | `settings-pages-reached` | `apps/ClientAppleTests/SettingsIndexTests.swift` | "Each page of Settings has a row or a page that leads to it" |
| BIOMETRY-1 | `biometry-presentation-maps-all-types` | `apps/ClientAppleTests/BiometryPresentationTests.swift` | "Biometry types map to their own labels and glyphs" |
| TRACKPAD-DOTS-1 | `trackpad-dot-matrix` | `apps/ClientAppleTests/TrackpadDotFieldTests.swift` | "An idle field lights no dot and touch illuminates a smooth radial gradient" |
| TRACKPAD-DOTS-1 | `trackpad-dots-rest`, `trackpad-dots-visible` | `apps/ClientAppleTests/TrackpadRestTests.swift` | "Still dots cost no frame and stay after a touch" |
| TRACKPAD-DOTS-1 | `trackpad-rest-opacity` | `apps/ClientAppleTests/TrackpadRestTests.swift` | "The still dots follow the appearance and go away while the Mac is blocked" |
| TRACKPAD-DOTS-1 | `trackpad-word-three-sessions`, `trackpad-word-room` | `apps/ClientAppleTests/TrackpadRestTests.swift` | "The word shows until the first touch in three Sessions" |

These tests also guard the screens, with no marker:

- "The Pair Device code renews on the local network path when its ticket expires" in `apps/HostMacTests/HostRemoteSetupTests.swift`.
- "Opening the General pane refreshes startup status changed in System Settings" in `apps/HostMacTests/HostReleaseLifecycleTests.swift`.
- `MacDetailsTests` in `apps/ClientAppleTests/MacDetailsTests.swift` checks the saved addresses below each way, confirmation-gated Mac removal and Mac Icon inference.
- `FoldablePoseLayoutTests+HardwareInput` in `apps/ClientAppleTests/FoldablePoseLayoutTests+HardwareInput.swift` checks full-screen iPad layout and the overlay More bar.
- `PrivacySnapshotUITests` in `apps/ClientAppleUITests/PrivacySnapshotUITests.swift` makes sure that the privacy lock covers the App Switcher snapshot.

The owner approves the look of each screen from its PNGs. No automated control examines the look.
