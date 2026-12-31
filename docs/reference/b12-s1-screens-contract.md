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
| Client | `workspace-split` | W2 | The Mac picture at full width, the Mac keyboard and a dark trackpad with a reactive dot matrix under each touch. |
| Client | `workspace-split-trackpad` | W1 | The Mac picture and a large trackpad, with the keyboard hidden. |
| Client | `workspace-split-touch`, `workspace-split-touch-keyboard` | `#198` | Split View with direct touch and no arrow, without and with the keyboard. The store pictures use them. |
| Client | `workspace-function-keys` | W1 | The same keyboard with the `fn` layer: F1 to F12, marks, system and media keys. |
| Client | `workspace-space-click` | W1 | One finger moves the pointer, and the Space key is orange and shows Click. |
| Client | `workspace-tabletop` | W3 | The keyboard in the bottom half, and the bar at the bottom edge. |
| Client | `workspace-full-touch` | W4 | The Mac picture on the whole screen with direct touch and one floating button. |
| Client | `surface-notice` | W1 | The surface notice as rounded glass with a glyph, as many lines as the text needs and one action. |
| Client | `workspace-blocked` | W1 | The banner names an open password field and the next step, and the button has an orange mark. |
| Client | `workspace-simulator` | `#163` | The badge of Simulator Fingers over the Mac picture. |
| Client | `workspace-gamepad` | `#247` | The gamepad on the Mac picture. Upright, the picture is above it. |
| Client | `workspace-gamepad-places` | `#247` | The controls while a person moves them. |
| Client | `workspace-gamepad-settings` | `#247` | The keys, the speed and the tilt of the gamepad. |
| Client | `workspace-pencil` | `#165` | The badge of Draw With Pencil over the Mac picture. |
| Client | `workspace-mac-panel-simulator` | `#163` | This Mac with a mode that is on: a filled tile with a check mark. |
| Client | `workspace-locked` | `#238` | The banner names a locked Mac and the setting Unlock With iPhone. |
| Client | `pair-mac` | P5, M1 | The scanner fills the sheet, with a rounded viewfinder and "Enter Details Instead". |
| Client | `pair-mac-manual` | P5 | The manual page with grouped fields and footnotes. |
| Client | `tailnet-sign-in` | P5 | A name card, the approval reach card, a progress line and one primary button. |
| Client | `display-focus` | P1, P3 | Grouped cards for Vetro Display, the displays and the Focus Window rows. |
| Client | `cloudflare-access` | P3 | Grouped cards with short titles and footnotes. |
| Client | `privacy-lock` | P1 | The Vetro mark, one title and one glass Unlock button. |
| Client | `settings` | P1 | Grouped Settings cards with glyph tiles, values, and close button. |
| Client | `settings-general` | P1 | The General page with Appearance options for System, Light and Dark. |
| Client | `settings-start` | P1 | The Start page with its sentence and three choices. |
| Client | `settings-keyboard-trackpad` | P3 | The Keyboard and Trackpad page with Arrange Keys and Gestures. |
| Client | `settings-security` | P1 | The Security page with the App Lock switch and session protection rows. |
| Client | `settings-plan` | P1 | The Plan page with the current plan, See Prices and the legal links. |
| Client | `settings-diagnostics` | P3 | The Diagnostics page with build mode, protocol, session, Input Check and video decoder rows. |
| Client | `settings-about` | P1 | The About page with version, build mode and open-source licenses, with 0 web addresses. |
| Client | `settings-device-groups` | `#262` | The Device Groups page with each group, its count of Macs and an Add row. |
| Client | `mac-details` | P5 | The Mac details sheet with reach card, saved routes, Connection Check, Cloudflare Sign-In, Wake Mac, Mac Icon, group and Remove Mac. |
| Client | `tailscale-page` | P3 | The Tailscale page with signed-in card, remote access switch, device name, Connection, Paired Macs and Sign Out. |
| Client | `tailnet-join-card` | P5 | The reach cards for Sign In, account mismatch and Ready states. |
| Client | `upgrade` | P1, `#267` | The payment page with the 3 free days, both prices, the first payment date and one button. |
| Client | `upgrade-no-free-days` | `#267` | The same page for a person who used the free days. |
| Client | `upgrade-ended` | `#267` | The same page after the end of a plan, with its date. |
| Client | `upgrade-cancel` | `#267` | The page after a one-time purchase while a subscription still renews. |
| Client | `upgrade-payment-failed` | `#267` | The page while the App Store tries a failed payment again. |
| Client | `connection-check` | P5 | The Connection Check sheet with the Tailnet reach card, grouped route diagnostics and Run Again. |
| Client | `lobby` | P2 | The lobby with Settings and Add Mac buttons and one card of Macs. |
| Client | `lobby-search`, `lobby-search-empty` | `#262` | The results of the search on the first screen, and the card for no result. |
| Client | `lobby-narrow` | `#262` | The first screen of an iPad in a narrow window. |
| Client | `workspace-full-display` | `#262` | An upright phone with the full picture of the Vetro Display. Only the Mac shows. |
| Client | `lobby-checking` | `#240` | Two paired Macs wait for Tailscale. Each row keeps its name and state. |
| Client | `lobby-home` | `#262` | The first screen for the store pictures, with the local network only. |
| Client | `free-up-space-home` | `#262` | Free Up Space for a person with no developer tools. |
| Client | `mac-status-home` | `#262` | One medium and one small status widget of a Mac with no battery. |
| Client | `lobby-found` | `#241` | The first screen with a Mac that the Client finds on the network. |
| Client | `lobby-asleep` | `#238` | The first screen after the Mac went to sleep, with Wake Mac. |
| Client | `lobby-no-network` | `#238` | The first screen after all reconnect tries failed, with Connect Again. |
| Client | `lobby-waiting` | `#238` | The first screen while this device has no network. |
| Client | `lobby-reconnecting` | `#238` | The first screen while the phone connects again after a lost Session. |
| Client | `lobby-empty` | P2 | The first screen with two steps and the Scan the Code button. |
| Client | `workspace-ipad-keyboard` | W4 | The full-screen iPad workspace with a hardware keyboard, hidden deck and floating More button. |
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
| Host | `devices` | P2, M2 | The Devices pane with each paired Client and Revoke. |
| Host | `permissions` | M2 | The Permissions pane with the time of the last screen check and Check Now. |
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

- `KitPalette.standard` holds the canvas, card, divider and text tokens for light and dark (`apps/ClientApple/UI/Kit/KitPalette.swift`).
- `KitContrast.failures(in:)` lists each text token on each of its surfaces below 4.5:1, in each appearance (`apps/ClientApple/UI/Kit/KitContrast.swift`).
- `KitSheet`, `KitScrollPage`, `KitSection`, `KitRow`, `KitFieldRow`, `KitActionRow` and `KitPrimaryButton` give each sheet a round close button, grouped cards and footnotes (`apps/ClientApple/UI/Kit/KitSheet.swift`).
- In DEBUG builds, `--vetro-ui-test-screen <name>` opens one screen of `ClientScreen` in the gallery (`apps/ClientApple/VetroClientApp.swift`, `apps/ClientApple/ScreenFixtures/`). A Release build holds 0 copies of that argument.
- `ScreenGalleryUITests` saves a light and a dark screenshot of each requested Client screen (`apps/ClientAppleUITests/ScreenGalleryUITests.swift`).
- `HostScreenGalleryTests` renders each requested Host screen in `VetroHostTests` (`apps/HostMacTests/HostScreenGalleryTests.swift`, `apps/HostMacTests/ScreenFixtures/`).
- `scripts/export-screens.sh` runs the Client screens on `iPhone 18 Pro` and on the first iPad of iOS 27.3, in simulators that it creates and removes. It exits 1 for an unknown screen and for a PNG under 1 KB. Each simulator shows Friday, 9:41 and a full battery. The sample Mac and the sample widgets show the same time.
- `SampleDesktop` draws the Mac picture of each Session screen (`apps/ClientApple/ScreenFixtures/SampleDesktop.swift`). It also gives the place of a task and of Share, so the frame of Ask stands around the control that it names. `SampleScenes` draws a walk to a lighthouse for the gamepad and a drawing for the Pencil. Both are our own drawings. A name with `@black` or `@white` shows a plain picture in its place. So another tool can put its own Mac picture below the controls.
- Next to each Client PNG, a JSON file gives the place of each named element as a part of the screen.
- `VETRO_SCREENS_ROOT` sets the output folder. `VETRO_IPAD_TYPE_NAME` selects the iPad, and `VETRO_IPAD_TURNED` turns it. `VETRO_READY_BUILD` names the derived data of a finished Client build. The script then does not build the Client. `VETRO_DUO_SIMULATOR` names an open iPhone Duo for its pictures too.

## Workspace deck and keyboard

- `docs/reference/b20-s1-screen-models-contract.md` gives the facts of the Session screen. It replaces the deck bar and the status pill of this contract.
- The bar keeps its first slot for the shortcut bar. Each offered action shows one time, in the bar or in More.
- When the bar is too narrow, Hide Keyboard or Hide Trackpad moves to More first, then Display and Focus, then the input switch. Zoom moves last, because only its bar control zooms with a drag.
- In the tabletop pose, the bar sits below the input. In each other pose, it sits above the input.
- `docs/reference/b20-s1-screen-models-contract.md` gives the keys, the `fn` layer and the arrangements of the keyboard. It replaces the function rows and the symbol pages of this contract.
- `TrackpadSurfaceView` renders a reactive dot matrix on a dark rounded panel through `TrackpadDotField` and `TrackpadDotFieldRenderer` (`apps/ClientApple/UI/TrackpadSurfaceView.swift`).

## Client sheets and banners

- Pair Mac opens on the scanner. "Enter Details Instead" opens the manual page (`apps/ClientApple/UI/PairingSheetView.swift`).
- `QRCameraScannerView.manualEntryButtonTitle` holds that button title. The camera texts name the same button (`apps/ClientApple/Pairing/QRCameraScannerView.swift`).
- The tailnet sign-in, Windows and Cloudflare Sign-In sheets use the kit cards (`apps/ClientApple/UI/`).
- `PrivacyLockOverlayView` shows the Vetro mark, one title and a glass Unlock button (`apps/ClientApple/UI/PrivacyLockOverlayView.swift`).
- Each message on the Mac picture is a `KitBanner`: rounded glass, all lines of its text and buttons of 44 points. Only the live text of a dictation stops at 2 lines (`apps/ClientApple/UI/Kit/KitBanner.swift`).
- A reconnection has a card on the first screen, so nothing covers Settings and Add Mac (`apps/ClientApple/UI/ReconnectionCardView.swift`).

## Client Settings, lobby, iPad full-screen pose and biometry (B12/S2)

- `SettingsIndex.rows` holds the 8 rows of Settings (`apps/ClientApple/UI/Settings/SettingsIndex.swift`).
- `SettingsSheetView` shows them in 3 cards (`apps/ClientApple/UI/Settings/SettingsSheetView.swift`). `docs/reference/b20-s9-function-search-contract.md` holds the search.
- `ClientAppearancePreference` stores System, Light or Dark and applies it at app launch (`apps/ClientApple/VetroClientApp.swift`).
- `AboutSettingsContent` holds the version, build mode and open-source licenses, with 0 web addresses (`apps/ClientApple/UI/Settings/AboutSettingsView.swift`).
- `docs/reference/b20-s8-function-homes-contract.md` gives the place of each function. It replaces the Macs page and the Cloudflare page of this contract.
- `MacDetailsSections` and `MacDetailsModel` show each saved route, Mac Icon, group picker and confirmation-gated removal (`apps/ClientApple/UI/Macs/`).
- `TailnetPageView`, `TailnetJoinCardView`, `PersonalUpgradeSheetView` and `ConnectionCheckSheetView` use the grouped kit cards and system glyphs (`apps/ClientApple/UI/`).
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
- An empty search lists Remote Access, Devices, General and Permissions in that order. "updat" finds the two update functions. "zzz" finds nothing and shows one empty line [criterion:PANES-1].
- 0 keys share a keycode outside the paired modifiers, and the 4 arrows send 0x7B to 0x7E [criterion:KEYS-1].
- A QR detector reads the same pairing URI from the rendered tile with the mark, in light and in dark. A blank tile decodes to nothing [criterion:QR-1].
- Settings has 9 rows in 3 cards. About holds 0 web addresses [criterion:SETTINGS-1].
- Face ID, Touch ID, Optic ID and no biometry map to their own label and glyph. The overlay and the messages read that function [criterion:BIOMETRY-1].
- The trackpad stays blank at rest, lights a dot matrix under touches, pulls dots on springs, and fades to idle on lift. Its display link stops when idle or detached, and Reduced Motion clears displacement [criterion:TRACKPAD-DOTS-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| KIT-1 | `kit-text-contrast` | `apps/ClientAppleTests/ClientKitTokensTests.swift` | "Each text token reaches 4.5:1 on each of its surfaces in light and in dark" |
| KIT-1 | `kit-contrast-negative` | `apps/ClientAppleTests/ClientKitTokensTests.swift` | "A text token set to its card color fails on the card in light and in dark" |
| PANES-1 | `settings-pane-search` | `apps/HostMacTests/HostSettingsPaneTests.swift` | "The search keeps each pane and each function whose name holds the query" |
| KEYS-1 | `keyboard-unique-keycodes` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "Only the two Space keys of the halves send the same key" |
| KEYS-1 | `keyboard-arrow-keycodes` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "The arrows move the cursor, and with fn they move by page" |
| QR-1 | `pair-qr-decodes` | `apps/HostMacTests/PairDeviceQRTests.swift` | "A QR detector reads the pairing URI back from the tile with the Vetro mark" |
| QR-1 | `pair-qr-blank-tile` | `apps/HostMacTests/PairDeviceQRTests.swift` | "A blank tile with the Vetro mark decodes to nothing" |
| SETTINGS-1 | `settings-rows` | `apps/ClientAppleTests/SettingsIndexTests.swift` | "Settings has nine rows in three cards" |
| BIOMETRY-1 | `biometry-presentation-maps-all-types` | `apps/ClientAppleTests/BiometryPresentationTests.swift` | "Biometry types map to their own labels and glyphs" |
| TRACKPAD-DOTS-1 | `trackpad-dot-matrix` | `apps/ClientAppleTests/TrackpadDotFieldTests.swift` | "Idle field renders zero dots and touch illuminates a smooth radial gradient" |

These tests also guard the screens, with no marker:

- "The Pair Device code renews on the local network path when its ticket expires" in `apps/HostMacTests/HostRemoteSetupTests.swift`.
- "Opening the General pane refreshes startup status changed in System Settings" in `apps/HostMacTests/HostReleaseLifecycleTests.swift`.
- `MacDetailsTests` in `apps/ClientAppleTests/MacDetailsTests.swift` checks saved route rows, confirmation-gated Mac removal and Mac Icon inference.
- `FoldablePoseLayoutTests+HardwareInput` in `apps/ClientAppleTests/FoldablePoseLayoutTests+HardwareInput.swift` checks full-screen iPad layout and the overlay More bar.
- `PrivacySnapshotUITests` in `apps/ClientAppleUITests/PrivacySnapshotUITests.swift` makes sure that the privacy lock covers the App Switcher snapshot.

The owner approves the look of each screen from its PNGs. No automated control examines the look.
