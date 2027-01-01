# B20/S10 First Screen Macs Contract

This document gives the state of each Mac on the first screen, the cover in the app switcher and the screen that stays on (`#240`, `#282`).

## State of a Mac

- On an iPhone, each paired Mac has its own card with its name, its state and its battery (`apps/ClientApple/UI/LobbyMacCard.swift`). `docs/reference/b20-s15-ipad-first-screen-contract.md` gives the iPad. The address is in the details of the Mac and never in the list.
- `MacState.of(fact:missed:now:)` is a pure rule (`apps/ClientApple/State/MacState.swift`). It gives Ready, Locked, Asleep, Checking or the reason of a missed check.
- A fact comes from a Session, from a check, from a connection that fails or from a wake. Ready and Locked are valid for 5 minutes, and so is the battery.
- Asleep is valid for 30 minutes, because a check can wake a sleeping Mac. The widget marks each state as old after 5 minutes (`docs/reference/b08-s1-os-surfaces-contract.md`).
- A battery sample has its own age. A later state of the Mac does not make it new again.
- The end of a Session writes the state one time (`WorkspaceStore.noteSessionEnd(_:)`). End Session gives Ready or Locked, the sleep of the Mac gives Asleep, and a lost Session gives no state. The widget reads the same state.
- `docs/reference/session-end-contract.md` holds the cause of each end and its card.
- Lock, Sleep and Wake from Siri, Shortcuts or Control Center write the state of the row and of the widget.
- A reconnection after a lost Session gives Ready and asks for one battery sample.
- The app restores the saved states before its first check, and the same age rules apply.

## Mac icon

- When both devices support feature bit 41, the phone requests a missing icon in the encrypted Session. The Mac answers at most once per Session. The icon comes from macOS. It can show the model and finish that macOS supplies. The Mac sends no serial number or screen image for this icon.
- The phone accepts one 192 by 192 pixel PNG of at most 48 KiB from the current Mac. It keeps a protected copy for that pairing and removes it with the Mac.
- A symbol that the person chose takes precedence. System restores the image. An older Mac or a missing image keeps the usual symbol. Widgets keep their symbols.

## Check of a Mac

- Each row shows Checking with one dot while Tailscale starts. The dot stays still with Reduce Motion. The first screen adds a card only when it has an action. Retry appears after 15 seconds without progress. Mac Details keeps the full status.
- The first screen checks each Mac with no valid fact, and all Macs at the same time (`WorkspaceStore.checkMacs()`).
- A check first asks the Mac at its address on this network, as a connection does. Then it does one handshake for each saved route, until one route answers. It starts no Session.
- Each answer that the Mac signs with its key proves that it is awake. This holds also when the Mac is busy, refuses this device or has another version of Vetro. Another Mac at the saved address proves nothing. A refusal by Tailscale or by a Quick Tunnel arrives before the key, so it proves nothing.
- A route that needs a Cloudflare sign-in gives no proof. The row then asks for the sign-in, and a tap opens the sign-in. After the sign-in, the check starts again.
- When Tailscale is off on this device, the row says that the Mac is out of reach. With no network, the phone asks no Mac, and each row says so. The known states return with the network.
- With no answer, the row says so and names sleep as a possible cause. For a Mac with only a local address, the row also names another Wi-Fi. When this device is on cellular, the row says `Away from its Wi-Fi` (`MissedMac.named(isOnlyLocal:network:)`).
- The check always asks the Mac first, also on cellular. A Mac on the hotspot of the phone and a Mac behind a VPN answer on a local address, so they are not away. The next check waits 30, 60, 120 and then 300 seconds.
- The checks start again with no wait when the network, the found Macs, the paired Macs or Tailscale change. A pull on the list checks each Mac again. An answer keeps a valid Locked and a valid battery.
- A hidden first screen, a Session, a running connection and a reconnection stop the checks. The checks start again at their end.
- The page of a Mac asks all its addresses at the same time when it opens, except for a Mac known as asleep (`WorkspaceStore.checkWays(of:for:)`). It also asks a Mac that is Ready. `docs/reference/b20-s8-function-homes-contract.md` gives the rules of the page.
- The first screen and the page write the same state (`WorkspaceStore.note(_:of:seenBefore:)`). An answer from an earlier network changes no state. Two checks at the same time count one silence one time.

## A tap on a Mac that sleeps or gives no answer

- With no open Session, the list stays during the try (`PendingConnectAttempt.staysInList`). The row says Connecting, and Cancel is below it. VoiceOver reads the name of the Mac.
- The try has the full time of a connection. When it fails, the age of Asleep stays the same.
- A second tap on the same Mac does nothing. A tap on another Mac ends the try and opens that Mac.
- The end of the try is in the card of the same Mac (`docs/reference/session-end-contract.md`).
- In one column, the row of a sleeping Mac says `Asleep · Tap to try`. VoiceOver reads Asleep and the hint of the row. In the sidebar, a tap selects the Mac, so the row says only Asleep.
- The windows of such a Mac do not show (`WorkspaceStore.windowsInReach(of:)`). They return when the Mac answers.

## A Mac away from its Wi-Fi

`AwayStep` gives the next step of a Mac, and `AwayCard.of(_:)` gives at most one card for it (`apps/ClientApple/State/AwayAccess.swift`).

- A Mac with only a local address, or with no sign-in on this device, has one quiet line in its card. A Mac with an own Cloudflare address already works away from home, so it has no line and no offer. The line says that it works on the same Wi-Fi, and it opens the page Use This Mac from Anywhere (`AwayAccessPageView`).
- The page shows both ways, Wi-Fi and Tailscale, and one main button for the present state. It says that the Mac must be awake.
- Wi-Fi has a check mark only during a Session on the local network or after an answer of the Mac on it (`HomeWay`). A Mac that Bonjour shows and that does not answer has the line of its state, for example "No answer. It possibly sleeps."
- The first time that this device is away, the card of the Mac says that the Mac works only on its own Wi-Fi. It offers a reminder and one more try. After the reminder starts, only a tap on the Mac shows this card again. This tap tries the Mac first.
- The reminder uses no notification and no location. When the Mac answers on its network again, its card offers the setup until the person taps Set Up or Not Now. An answer through a VPN on cellular is no return to the Mac. A VPN on another Wi-Fi looks like a return, and Vetro cannot see the difference.
- The away card takes the place of the card of a failed connection. A tap on the reminder ends both.
- During a Session with the Mac, the page has no button that connects again.
- After the first Session on the local network, this device shows one offer below the last Mac. A Mac with an answered reminder gets no offer. It never shows during the practice, and Not Now ends it for good.
- A Tailscale state of this device, such as an expired sign-in, shows one card below the last Mac and not one card for each Mac. On an iPad with two columns, this card is on the page of each Mac that uses Tailscale, and it names this Mac. A state of one Mac, such as another account, shows in the card of this Mac.
- When Tailscale is off or signed out on this device, the card returns only for a Mac that does not answer.
- When the card of a Mac shows an end, its help card does not show. A step of Tailscale is then in the card of the end. With such a step, the card below the last Mac goes away too, so one card gives the step and not two.
- The sign-in sheet asks a Mac by itself only when the person chose this Mac. It compares the key of the connected Mac with the key of the chosen one. For another Mac, and for a sign-in from Settings, the person taps Approve first. Whoever opens the sign-in page decides which Tailscale network this device joins.
- The saved wish belongs to one Mac. The end of the Pairing deletes it.

## Order

A Mac that waits for an approval comes first. The Macs of the Sessions of the last 5 minutes follow, and the newest comes first. The other Macs keep the order of the pairing.

## Battery

The phone asks for one sample when a Session starts and when This Mac opens. The watch stops after the sample. An open Mac Resources sheet keeps it.

## App switcher

- Each inactive moment covers the window when a Mac is paired, found or waits for Tailscale, with App Lock on or off (`WindowPrivacyCoverCoordinator`). The cover is a blur of a few color cells or a plain page, as the Privacy setting says (ADR 0034).
- With no Mac, the level Relaxed adds no cover, because the app shows nothing of a Mac. Each other level and each mix in Customize covers the window also then.
- Pair Mac gets the cover also with no Mac, because it shows typed keys. While iOS can still ask for the camera, the page stays without it.
- A question that Vetro asked and a Face ID check of one Mac action keep the page sharp. The iPhone keyboard in a password field of the Mac does the same. When the question ends and Vetro is still not active, the cover shows. In the background, the cover always shows.

## Screen stays on

`WorkspaceStore.holdScreen(for:_:)` asks iOS to keep the screen on while the Mac picture shows. The end of the Session and App Lock give the control back to iOS. A pairing uses the same rule.

## Limits

- A Mac with no Session in the last 5 minutes shows Ready also when it is locked, and it shows no battery. `B21/S3` adds the status request that can change this.
- No person measured the Auto-Lock time on a real device yet.

## Acceptance criteria

- Given a Mac that answers, then its row says Ready, Locked or Asleep. It shows the battery when the sample is younger than 5 minutes. A Mac that sleeps, gives no answer or refuses this device shows 0 windows [criterion:MACS-1].
- Given a Mac with no answer, then its row says so, and the checks wait longer each time. A tap on it keeps the list and shows the end in its card [criterion:MACS-2].
- Given the end of a Session, then the row and the widget show the same state [criterion:MACS-3].
- Given the app switcher, then 0 readable names and 0 readable texts of a Mac show, with App Lock on and off. The colors of the screen can show [criterion:MACS-4].
- Given a Session that shows the Mac, then the screen stays on. Given its end or App Lock, then the Auto-Lock of iOS works [criterion:MACS-5].
- Given VoiceOver, then each row speaks the name, the state and the battery [criterion:MACS-6].
- Given two Macs that wait for Tailscale, then each has one row until it needs an action [criterion:MACS-7].
- Given a Mac with only a local address that is not known as asleep, and a device on cellular, then Vetro tries the Mac first. After silence, the row and the card say that the Mac is away from its Wi-Fi, and 0 texts say that it sleeps [criterion:MACS-9].
- Given the away card, then the reminder shows at the Mac, and 1 tap ends it. The device gets 1 offer, and 0 offers during the practice [criterion:MACS-10].
- Given a Mac with a new Tailscale address, then 1 tap connects this device. A Mac that the person did not choose gets 0 sign-in pages. The success shows only for a way that is ready. An expired sign-in of this device shows 1 card and not 1 for each Mac [criterion:MACS-11].
- Given a paired Mac with a system icon, then the app can show its image after a Session and forgets it on removal [criterion:MACS-8].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MACS-1 | `mac-state-table`, `mac-answer`, `battery-one-sample`, `mac-order` | `apps/ClientAppleTests/MacStateTests.swift` |
| MACS-1 | `battery-age` | `apps/ClientAppleTests/MacCheckTests.swift` |
| MACS-2 | `mac-check-scope`, `mac-check-pull`, `mac-check-route`, `mac-check-reconnect`, `mac-check-old` | `apps/ClientAppleTests/MacCheckTests.swift` |
| MACS-1 | `mac-windows-hide` | `apps/ClientAppleTests/AsleepTryTests.swift` |
| MACS-2 | `asleep-try-in-list`, `asleep-try-other-mac`, `asleep-try-from-session`, `asleep-try-row` | `apps/ClientAppleTests/AsleepTryTests.swift` |
| MACS-3 | `session-end-state`, `session-end-older-mac` | `apps/ClientAppleTests/MacStateTests.swift` |
| MACS-3 | `mac-state-restart` | `apps/ClientAppleTests/MacCheckTests.swift` |
| MACS-4 | `app-switcher-cover`, `app-switcher-waiting-mac`, `app-switcher-chosen-cover`, `app-switcher-pair-page` | `apps/ClientAppleTests/AppSwitcherCoverTests.swift` |
| MACS-4 | `app-switcher-no-mac` | `apps/ClientAppleUITests/PrivacySnapshotUITests.swift` |
| MACS-5 | `session-screen-on`, `session-screen-off` | `apps/ClientAppleTests/AppSwitcherCoverTests.swift` |
| MACS-6 | `first-screen-voice` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| MACS-7 | `first-screen-checking` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| MACS-9 | `away-name`, `away-asks-first`, `away-tap`, `away-card`, `away-one-card`, `away-network-card` | `apps/ClientAppleTests/AwayAccessTests.swift` |
| MACS-10 | `away-reminder`, `away-offer`, `away-offer-cloudflare`, `away-vpn` | `apps/ClientAppleTests/AwayAccessTests.swift` |
| MACS-11 | `away-step`, `away-in-session`, `away-connect`, `away-silent-mac` | `apps/ClientAppleTests/AwayAccessTests.swift` |
| MACS-11 | `away-page`, `away-page-words`, `away-page-answer`, `away-details`, `tailnet-sheet-page`, `no-tailnet-word` | `apps/ClientAppleTests/AwayAccessTests+Pages.swift` |
| MACS-11 | `away-device-card`, `away-device-page`, `away-device-other-page` | `apps/ClientAppleTests/DeviceReachCardTests.swift` |
| MACS-11 | `tailnet-sheet-asks` | `apps/ClientAppleTests/SignInApprovalSenderTests.swift` |
| MACS-8 | `mac-hardware-wire` | `Tests/CoreProtocolTests/WindowsProtocolTests.swift` |
| MACS-8 | `host-hardware-icon` | `apps/HostMacTests/WindowIconTests.swift` |
| MACS-8 | `client-mac-icon`, `client-mac-icon-invalid` | `apps/ClientAppleTests/WindowIconTests.swift` |

`formal/FirstScreenMacs.tla` holds the facts, the cover, the screen and the checks. `formal/AwayAccess.tla` holds the way from the first try to the reminder. `mac-state-table` holds each age.
