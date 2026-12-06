# B12/S1 Screens Contract

This document maps each B12/S1 screen to its reference key.
It gives the facts of the B12/S1 code, each with its file.
It maps the criteria of B12/S1 to automated controls.
The plan `docs/plans/vetro-v1/B12.md` records the decisions D1 to D18.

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

## Screen map

`scripts/export-screens.sh all` writes a light and a dark PNG of each of these 25 screens under `.build/screens/<app>/`.

| App | Screen | Reference | Target |
|---|---|---|---|
| Client | `workspace-trackpad` | W2 | The status pill on top. The deck bar above a dark trackpad panel with a ring at each touch. |
| Client | `workspace-keyboard` | W1 | The deck bar above the full Mac keyboard with the system action row. |
| Client | `workspace-function-keys` | W1 | The same keyboard with the F1 to F12 row. |
| Client | `workspace-tabletop` | W3 | The keyboard in the bottom half, and the bar at the bottom edge. |
| Client | `surface-notice` | W1 | The surface notice as a glass capsule with a glyph, one line and one action. |
| Client | `pair-mac` | P5, M1 | The scanner fills the sheet, with a rounded viewfinder and "Enter Details Instead". |
| Client | `pair-mac-manual` | P5 | The manual page with grouped fields and footnotes. |
| Client | `tailnet-sign-in` | P5 | A name card, the approval reach card, a progress line and one primary button. |
| Client | `display-focus` | P1, P3 | Grouped cards for Vetro Display, the displays and the Focus Window rows. |
| Client | `input-check` | P3 | Grouped value rows. |
| Client | `device-groups` | P2 | A card of groups with a Host count and an Add row. |
| Client | `cloudflare-access` | P3 | Grouped cards with short titles and footnotes. |
| Client | `privacy-lock` | P1 | The Vetro mark, one title and one glass Unlock button. |
| Client | `failover-banner` | W1 | The failover banner as a glass capsule. |
| Host | `remote-access` | M2 | The Remote Access pane with the hosting card, the Remote Address row and the 6 groups. |
| Host | `remote-access-signed-out` | M2 | The same pane before sign-in. |
| Host | `remote-access-expiring` | M2 | The same pane with a key that expires soon. |
| Host | `pair-device` | M1 | The Pair Device sheet with the QR on a white tile with the Vetro mark. |
| Host | `pair-device-manual` | M1 | The same sheet with the manual details and the code prompt. |
| Host | `sign-in-approval` | M1 | The sign-in approval panel with a header glyph, a title, one line and 2 buttons. |
| Host | `general` | M3 | The General pane with the update card, the channel picker and Launch at Startup. |
| Host | `devices` | P2, M2 | The Devices pane with each paired Client and Revoke. |
| Host | `permissions` | M2 | The Permissions pane with Screen Recording and Accessibility rows. |
| Host | `menu-bar` | M2 | The menu bar panel with a permission banner. |
| Host | `menu-bar-sharing` | M2 | The menu bar panel during a Session. |

## Client kit and gallery

- `KitPalette.standard` holds the canvas, card, divider and text tokens for light and dark (`apps/ClientApple/UI/Kit/KitPalette.swift`).
- `KitContrast.failures(in:)` lists each text token on each of its surfaces below 4.5:1, in each appearance (`apps/ClientApple/UI/Kit/KitContrast.swift`).
- `KitSheet`, `KitScrollPage`, `KitSection`, `KitRow`, `KitFieldRow`, `KitActionRow` and `KitPrimaryButton` give each sheet a round close button, grouped cards and footnotes (`apps/ClientApple/UI/Kit/KitSheet.swift`).
- In DEBUG builds, `--vetro-ui-test-screen <name>` opens one screen of `ClientScreen` in the gallery (`apps/ClientApple/VetroClientApp.swift`, `apps/ClientApple/ScreenFixtures/`). A Release build holds 0 copies of that argument.
- `ScreenGalleryUITests` saves a light and a dark screenshot of each requested Client screen (`apps/ClientAppleUITests/ScreenGalleryUITests.swift`).
- `HostScreenGalleryTests` renders each requested Host screen in `VetroHostTests` (`apps/HostMacTests/HostScreenGalleryTests.swift`, `apps/HostMacTests/ScreenFixtures/`).
- `scripts/export-screens.sh` runs the Client screens on `iPhone 17 Pro` and on the first iPad of iOS 26.5, in simulators that it creates and removes. It exits 1 for an unknown screen and for a PNG under 1 KB.

## Workspace deck and keyboard

- `deckBarItems(for:)` gives the bar items and the More items for one pose, width and sign-in offer (`apps/ClientApple/UI/Deck/DeckBar.swift`). It is a pure function.
- The bar keeps its first slot for the shortcut bar. Each offered action shows one time, in the bar or in More.
- At a width of 700 pt or more, Input Check, Connection Check and the sign-in action join the bar. Below that width, they stay in More with Disconnect.
- When the bar is too narrow, Display and Focus moves to More first, then the input switch. Zoom moves last, because only its bar control zooms with a drag.
- In the tabletop pose, the bar sits below the input. In each other pose, it sits above the input.
- `WorkspaceStatusPill` shows the Mac name, the route word and a View-Only or Read-Only badge (`apps/ClientApple/UI/Deck/WorkspaceStatusPill.swift`).
- `MacKeyboardView.layout(page:functionRow:width:)` gives the function row, the number row, 3 character rows and a modifier row with the 4 arrow keys (`apps/ClientApple/UI/Deck/MacKeyboardLayout.swift`).
- The function row switches between Esc with the 5 actions of `SystemAction`, and F1 to F12.
- Each page shows a Shift key. The 2 symbol pages show it after "/", as a Mac keyboard does. Thus Shift with an arrow works on each page.
- `TrackpadSurfaceView` draws a ring at each touch point on a dark rounded panel (`apps/ClientApple/UI/TrackpadSurfaceView.swift`).

## Client sheets and banners

- Pair Mac opens on the scanner. "Enter Details Instead" opens the manual page (`apps/ClientApple/UI/PairingSheetView.swift`).
- `QRCameraScannerView.manualEntryButtonTitle` holds that button title. The camera texts name the same button (`apps/ClientApple/Pairing/QRCameraScannerView.swift`).
- The tailnet sign-in, Display and Focus, Input Check, Device Groups and Cloudflare Access sheets use the kit cards (`apps/ClientApple/UI/`).
- `PrivacyLockOverlayView` shows the Vetro mark, one title and a glass Unlock button (`apps/ClientApple/UI/PrivacyLockOverlayView.swift`).
- `FailoverStatusBannerView` is a glass capsule (`apps/ClientApple/UI/FailoverStatusBannerView.swift`).

## Host Settings window

- `HostSettingsPane.search(_:)` keeps each pane whose title or keyword holds the query, in pane order. No match gives one empty line (`apps/HostMac/UI/Settings/HostSettingsPane.swift`).
- `HostSettingsPane.firstLaunchPane(for:)` gives Remote Access on a first launch with no saved remote route, and nothing after that.
- `HostSettingsRoute` holds the selected pane and the Pair Device sheet state. The app, the menu bar panel and the window share one value (`apps/HostMac/UI/Settings/HostSettingsView.swift`).
- `RemoteAccessPane` holds the hosting card, the Remote Address row with Copy and Pair, and the Your Tailnet, Access, Connection, Paired Devices and Cloudflare groups (`apps/HostMac/UI/Settings/RemoteAccessPane.swift`).
- `GeneralPane`, `DevicesPane` and `PermissionsPane` hold the update, launch, paired Client and permission rows (`apps/HostMac/UI/Settings/`).

## Pair Device sheet

- The Pair Device sheet sits on the Settings window. The Pair button and the menu bar panel open it (`apps/HostMac/UI/Settings/PairDeviceSheet.swift`).
- `PairingCodeTile` asks `QRCodeRenderer` for correction level H and draws the Vetro mark on a white tile (`apps/HostMac/UI/RemoteSetupComponents.swift`, `apps/HostMac/Pairing/QRCodeRenderer.swift`).
- `keepPairingOfferFresh` renews an expired QR code while the Host hosts, on the local network path and on the tailnet path. It renews a Manual Details key when the key expires, or when the Host denies its code or its Quick Tunnel pairing (`apps/HostMac/State/HostSessionController+RemoteSetup.swift`).
- The sheet shows the manual details and the code prompt in place of the QR code.

## Menu bar panel

- `HostMenuBarView` shows 5 groups or fewer (`apps/HostMac/UI/HostMenuBarView.swift`). They are the status header, the permission banners, the Session card, the 2 actions and the footer.
- The permission banners show only while a permission is off. The footer holds the version and Quit.
- Pair Device opens the Settings window with the Pair Device sheet. Settings opens the window at Remote Access.
- The Session card holds the View-Only switch, the Session code and the screen summary.
- `HostAppSettingsSectionView` is gone. The General pane holds its rows.

## Acceptance criteria

- Each text token on each of its surfaces has a contrast ratio of 4.5:1 or more in light and in dark. A text token set to its card color fails [criterion:KIT-1].
- An empty search lists Remote Access, Devices, General and Permissions in that order. "updat" lists General only, and "zzz" lists 0 panes and one empty line. A first launch with no remote route opens Remote Access [criterion:PANES-1].
- The deck has 4 poses and 3 widths: 320, 393 and 1024 pt. In each, Disconnect, the input switch and Display and Focus show one time, in the bar or in More [criterion:DECK-1].
- 0 keys share a keycode outside the paired modifiers, and the 4 arrows send 0x7B to 0x7E [criterion:KEYS-1].
- A QR detector reads the same pairing URI from the rendered tile with the mark, in light and in dark. A blank tile decodes to nothing [criterion:QR-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| KIT-1 | `kit-text-contrast` | `apps/ClientAppleTests/ClientKitTokensTests.swift` | "Each text token reaches 4.5:1 on each of its surfaces in light and in dark" |
| KIT-1 | `kit-contrast-negative` | `apps/ClientAppleTests/ClientKitTokensTests.swift` | "A text token set to its card color fails on the card in light and in dark" |
| PANES-1 | `settings-pane-search` | `apps/HostMacTests/HostSettingsPaneTests.swift` | "The search keeps each pane whose title or keyword holds the query, in order" |
| PANES-1 | `settings-first-launch` | `apps/HostMacTests/HostSettingsPaneTests.swift` | "A first launch opens Remote Access only when no remote route is saved" |
| DECK-1 | `deck-keeps-core-actions` | `apps/ClientAppleTests/DeckBarTests.swift` | "The bar keeps Disconnect, input switch and Display and Focus on screen" |
| DECK-1 | `deck-shows-each-action-once` | `apps/ClientAppleTests/DeckBarTests.swift` | "Each offered deck action shows one time, in the bar or in More" |
| KEYS-1 | `keyboard-unique-keycodes` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "No two keys on a page share a keycode, outside the paired modifiers" |
| KEYS-1 | `keyboard-arrow-keycodes` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "The four arrow keys send 0x7B to 0x7E on each page and width" |
| QR-1 | `pair-qr-decodes` | `apps/HostMacTests/PairDeviceQRTests.swift` | "A QR detector reads the pairing URI back from the tile with the Vetro mark" |
| QR-1 | `pair-qr-blank-tile` | `apps/HostMacTests/PairDeviceQRTests.swift` | "A blank tile with the Vetro mark decodes to nothing" |

These tests also guard the screens, with no marker:

- "The Pair Device code renews on the local network path when its ticket expires" in `apps/HostMacTests/HostRemoteSetupTests.swift`.
- "Opening the General pane refreshes startup status changed in System Settings" in `apps/HostMacTests/HostReleaseLifecycleTests.swift`.
- `PrivacySnapshotUITests` in `apps/ClientAppleUITests/PrivacySnapshotUITests.swift` makes sure that the privacy lock covers the App Switcher snapshot.

The owner approves the look of each screen from its PNGs. No automated control examines the look.
