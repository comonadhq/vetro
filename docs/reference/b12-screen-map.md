# Vetro screens and their B12 targets

This table maps each current Client and Host screen to a reference screen, the gap and the target.
The references are input only. The images stay outside the repo with the owner. The descriptions use Vetro words and name no source app, site or account.
B12/S1, B12/S2 and B12/S3 are the sessions of the B12 brief. "None" means that B12 does not change the screen.

## Reference key

| Key | What the reference shows |
|---|---|
| P1 | Phone Settings sheet. Grouped rounded cards. Each row has a colored glyph tile, a title, a trailing value and a chevron. One row has a count badge. A round close button sits in the bar. A search field sits at the bottom. |
| P2 | Phone page of paired computers. One card of rows. Each row has a device glyph, a name, an address, a status word and an info button. An Add row sits in its own card. |
| P3, P4 | Phone network page. A signed-in card with the account. A toggle with a subtitle. Single rows with a footnote below each. A Connection card of value rows. A card of peer path words with a footnote. A red Sign Out row at the bottom. |
| P5 | Phone edit sheet over the page of computers. Round close and confirm buttons. One subtitle line. An address field. A reach card with a glyph and a check badge. A details row with a device kind picker. |
| M1 | Mac pair sheet over a settings window. A header glyph, a title and one instruction line. A QR code on a white rounded tile with a mark in the center. The device name with a glyph, the address, one footnote and a Done button. |
| M2 | Mac settings window. A sidebar with a search field, a status row with a subtitle, and pane rows with colored glyph tiles. The detail has back and forward buttons and a title. It has a status card with a red action, an address row with Copy and Pair, and a network card with a signed-in row, 2 toggles with subtitles, value rows with help buttons and a name field. |
| M3 | Mac General pane. An update card with Check Now. A channel picker with an info button. A label field. A remote input toggle. An app icon picker and a launch group. |
| W1 | Phone workspace. The Mac screen on top. A deck below it with a bar row and a full Mac keyboard. The bar has a layout chip, app shortcut glyphs, a large round dictation button in the center, an app grid button, Return, a pointer switch and More. The keyboard has a function row of system and media keys. |
| W2 | The same deck with a dark trackpad panel and a ring at the touch point. |
| W3 | A foldable phone in tabletop pose. The Mac screen fills the top half. The keyboard fills the bottom half, with a layout chip and an F1 to F12 chip above the keys. The bar sits at the bottom edge. |
| W4 | An iPad with a hardware keyboard. The Mac screen fills the iPad, with no on-screen controls. |

## Client screens that exist today

| # | Screen today | Reference | Gap | Target | Session |
|---|---|---|---|---|---|
| C1 | Lobby, `WorkspaceLobbyView.swift` | P2, P1 bar | A plain list. Device Group chips come first. Route tag capsules, a waveform button, a Remote Access section and a Security and Plan section. No Settings entry. Input Check sits in the bar. | Title Vetro. A round Settings button and a round Pair button in the bar. One card of Macs, each with a laptop or desktop glyph, name, address, one status word and an info button. An Add Mac row. A Device Group filter only when groups exist. An empty state with the Vetro mark and one Pair a Mac button. | B12/S2 |
| C2 | Remote Access section, `RemoteAccessSection.swift` | P1 | A lobby section with one Tailscale row. | Removed. The Tailscale row moves to the Settings sheet. This reverses B10 D29. | B12/S2 |
| C3 | Security and Plan section, inside the lobby | P1 | Face ID Lock, plan, upgrade and mode rows in the lobby. | Face ID Lock moves to Settings, Security. Plan and Upgrade move to Settings, Plan. Mode moves to Settings, Diagnostics. | B12/S2 |
| C4 | Tailscale page, `TailnetPageView.swift` | P3, P4 | The default inset list. Rows have no grouped cards. | A signed-in card with the account and tailnet name. The Remote access toggle with a subtitle. The device name row with a footnote. A Connection card with the address, expiry and home relay region. A Paired Macs card with path words and a footnote. A red Sign Out row at the bottom. No third-party logo (B10 D19). | B12/S2 |
| C5 | Tailnet sign-in sheet, `TailnetSignInSheetView.swift` | P5 | A form with a Close text button. | A round close button, one subtitle line, a name field card with a footnote, a progress line and one primary button. The approval rows show as a reach card. | B12/S1 |
| C6 | Pair Mac sheet, `PairingSheetView.swift` | P5, M1 | A QR and Manual segmented control. A section with the title "One-Time Noise Credentials". | The scanner fills the sheet, with a rounded viewfinder and one instruction line. A round close button. "Enter Details Instead" opens a manual page of grouped fields with footnotes. The success state shows a glyph, the Mac name and the address. | B12/S1 |
| C7 | Workspace, `WorkspaceRootView.swift` | W1, W2, W3 | A top strip with the Mac name, 6 bordered buttons and a red Done button. | A slim status pill on top with the Mac name, the route word and a View-Only or Read-Only badge. The deck in the controls region has a bar row with the input switch, zoom, Display and Focus, and More. More holds Input Check, Connection Check, the sign-in action and Disconnect. The center slot stays free for the B05/S3 dictation button. | B12/S1 |
| C8 | Mac keyboard, `MacKeyboardView.swift` | W1, W3 | A modifier strip with text labels, no number row, no function row, no arrow keys and a 123 key. | A function row, a number row, 3 letter rows and a modifier row with inverted-T arrow keys. Each modifier shows its glyph and a small word. The function row switches between system actions and F1 to F12. | B12/S1 |
| C9 | Trackpad, `TrackpadSurfaceView.swift` | W2 | A flat gray rectangle. | A dark rounded panel inside the deck. A reactive dot matrix lights up under each touch. | B12/S1 |
| C10 | Zoom control, `ZoomScaleControlView.swift` | W1 | A control in the top strip. | A compact control in the bar row. | B12/S1 |
| C11 | Display and Focus sheet, `DisplayFocusSheetView.swift` | P1, P3 | A form with Done text and plain sections. | Grouped cards. The Vetro Display toggle with an aspect picker. Display rows with a glyph and a check. Focus Window rows with the app name and a refresh button in the header. | B12/S1 |
| C12 | Input Check sheet, `InputCheckSheetView.swift` | P3 | Plain sections. | Grouped value rows in B12/S1. In B12/S2 it becomes the Keyboard and Trackpad page of Settings. | B12/S1, B12/S2 |
| C13 | Device Groups sheet, `DeviceGroupManagerSheetView.swift` | P2 | A form with a text field section. | A card of groups with a host count, an Add row and swipe to delete. In B12/S2 it opens from Settings, Macs. | B12/S1 |
| C14 | Cloudflare Access sheet, `CloudflareAuthSheetView.swift` | P3 | Plain sections with long headers. | Grouped cards with short titles and footnotes. | B12/S1 |
| C15 | Connection Check sheet | P5 | Plain route sections. | A reach card on top. A routes card with a route glyph, a state word and one action for each route. Later removed: Mac Details shows the ways in one section (`WaysSection.swift`). | B12/S2 |
| C16 | Upgrade sheet, `PersonalUpgradeSheetView.swift` | P1 | A plain plans section. | Grouped plan rows with the StoreKit prices of B11. | B12/S2 |
| C17 | Privacy lock overlay, `PrivacyLockOverlayView.swift` | P1 style | A plain stack. | The Vetro mark, one title and one glass Unlock button. | B12/S1 |
| C18 | Failover and surface banners | W1 style | A material rectangle. | A glass capsule with a glyph, one line and one action. | B12/S1 |
| C19 | Sign-in approval rows, `SignInApprovalSection.swift` | P5 | Plain labels and buttons. | A reach card with one action. | B12/S1 |
| C20 | Join card, `TailnetJoinCardView.swift` | P5 | A card inside the host row. | A reach card under its Mac row with one action. | B12/S2 |

## Client screens that the references show and Vetro does not have

| # | Screen | Needed | Reason | Session |
|---|---|---|---|---|
| N1 | Settings sheet with grouped rows and a search field | Yes | It gives each setting one home and empties the lobby of settings. | B12/S2 |
| N2 | Settings, Macs page with a count | Yes | It lists each paired Mac with Add Mac and Device Groups. | B12/S2 |
| N3 | Mac details sheet from the info button | Yes | It shows the name, the Mac kind, each way with its state, the group, Check Again and Remove. | B12/S2 |
| N4 | Settings, General page with Appearance | Yes | It offers System, Light and Dark. | B12/S2 |
| N5 | Settings, Keyboard and Trackpad page | Yes | It holds the Input Check rows. | B12/S2 |
| N6 | Settings, Security page | Yes | It holds Face ID Lock. | B12/S2 |
| N7 | Settings, Diagnostics page | Yes | It holds the build mode and the video decoder rows. | B12/S2 |
| N8 | Settings, About page with the version | Yes | It shows the version, the build mode and the open-source licenses, with 0 web addresses in App Store builds. | B12/S2 |
| N9 | iPad workspace with a hardware keyboard, as in W4 | Yes | The Mac screen gets the full window, and a floating bar keeps More. | B12/S2 |
| N10 | Themes page with named color themes | No | Appearance covers light and dark. A theme engine adds no control feature. | None |
| N11 | Terminal page | No | Vetro has no terminal feature. | None |
| N12 | Key row for remote shells | No | Vetro has no shell feature. | None |
| N13 | Startup command and port forward fields | No | Vetro has no terminal or port forward feature. | None |
| N14 | Address field in the Mac details sheet | No | The Pairing QR holds the routes and the keys. A typed address cannot carry them. | None |
| N15 | Control plane, UDP, device count and VPN rows on the Tailscale page | No | B10 D26 removed them. | None |
| N16 | Interface page with a layout mode | No | The deck follows the pose and the width. | None |
| N17 | Keyboard layout chip | No | A drawn key gives its label on each layout of the Mac, so a person has nothing to choose. | None |
| N18 | Dictation button and app shortcut glyphs in the bar | Yes | B05/S3 builds them. B12 keeps the center and leading slots free. | B05/S3 |
| N19 | Media, brightness and volume keys | Yes | They use `SystemAction` 9 to 16 at protocol version 6. B12 D22 and D23 keep them in scope. | B12/S3 |
| N20 | Full view (`workspace-full-touch`) | Yes | The Mac picture fills the screen, and one floating button opens the tools (`B20/S1`). | B20/S1 |

## Host screens that exist today

| # | Screen today | Reference | Gap | Target | Session |
|---|---|---|---|---|---|
| H1 | Menu bar panel, `HostMenuBarView.swift` | M2 status row | 9 sections in a 320 pt panel. | The status line, the sharing badge, the permission banners, the active Session line, Pair Device, Settings and Quit. | B12/S1 |
| H2 | Remote Setup window, `RemoteSetupView.swift` and `RemoteSetupStatusCard.swift` | M2 | A separate window. A Method card with a disabled Cloudflare row. Cards in a 580 pt scroll view. | The Remote Access pane of the Settings window. A hosting card with Start or Stop Hosting. A Remote Address row with Copy. View-Only, and the Tailscale, Access, Connection and Cloudflare groups. Devices holds the paired devices and Pair Device (`B20/S14`). | B12/S1 |
| H3 | QR tile and ticket ring, `RemoteSetupComponents.swift` | M1 | A QR inside the Remote Setup scroll view. | The Pair Device sheet. A header glyph, one instruction, the QR on a white tile with the Vetro mark, the Mac name, the address, the ticket ring and Done. | B12/S1 |
| H4 | Cloudflare section, `HostCloudflareSectionView.swift` | M2 | It sits in the menu bar panel. | A Cloudflare group in the Remote Access pane. B10/S3 adds the sign-in later. | B12/S1 |
| H5 | App settings section, `HostAppSettingsSectionView.swift` | M3 | Small controls at the bottom of the menu bar panel. | The General pane. An update card with the version and Check Now, a Stable or Beta channel picker and the Launch at Startup toggle. | B12/S1 |
| H6 | Pairing section of the menu bar panel | M1 | QR and manual buttons and the SAS prompt in the panel. | The Pair Device sheet holds the QR, the manual details and the SAS prompt. | B12/S1 |
| H7 | Paired peers section of the menu bar panel | P2, M2 | A plain list with Revoke. | The Devices pane. Each paired Client shows a glyph, its name, one state line and Remove. | B12/S1 |
| H8 | Permission banners of the menu bar panel | M2 | Only banners. | The Permissions pane with Screen Recording and Accessibility rows, a state word, Open System Settings and Recheck. The banners stay in the panel while a permission is off. | B12/S1 |
| H9 | Sign-in approval panel, `SignInApprovalPanel.swift` | M1 | A plain stack. | A header glyph, a title, one line that names the node, and 2 buttons. | B12/S1 |
| H10 | Sharing badge, `SharingBadgeWindowController.swift` | None | None. | No change. | None |

## Host screens that the references show and Vetro does not have

| # | Screen | Needed | Reason | Session |
|---|---|---|---|---|
| HN1 | Settings window with a sidebar, a search field and a status row | Yes | It gives each Host setting one home and shortens the menu bar panel. | B12/S1 |
| HN2 | Devices pane | Yes | It lists each paired Client with Remove. | B12/S1 |
| HN3 | Permissions pane | Yes | Vetro needs Screen Recording and Accessibility, and the owner must see their state in one place. | B12/S1 |
| HN4 | Interface, Themes, Terminal, Shortcuts, Integrations and Notifications panes | No | The Host has none of these features. | None |
| HN5 | App icon picker and app icon place picker | No | The Host is a menu bar app with one icon. B12 copies no icon art. | None |
| HN6 | Tags row and control plane row | No | The Access group already holds the tag filter. B10 keeps custom control planes out of scope. | None |
| HN7 | Version compatibility line | No | Protocol version 3 already refuses an old Client at hello with the update line. | None |
