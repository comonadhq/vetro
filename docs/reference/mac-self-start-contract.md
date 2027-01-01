# Vetro for Mac Self-Start Contract

This document gives the rules for the setup, the start, the sharing and the status line of Vetro for Mac. The decisions are in ADR 0016, ADR 0035 and ADR 0036.

## Setup

- One window shows one page at a time (`apps/HostMac/UI/Setup/HostSetupView.swift`). A rail at the left shows the three steps and marks the ones that are done or skipped.
- `hostSetupPage` selects the page from facts (`apps/HostMac/State/HostSetupPage.swift`). Its order is: place of the app, screen, control, code, practice, "At home and away".
- The Host saves if the setup is open or finished, and the skipped permissions. It saves no page. A Mac with a saved sharing choice and no saved setup never shows the window.
- The page of a permission looks at it each second. When control comes or the first picture works, the step gets its mark, and the next page follows after 0.8 seconds. With VoiceOver, the person clicks Continue.
- Show the Code turns sharing on and starts the listener, so macOS can ask about the local network then. The code shows when Bonjour accepts the name of the Mac, or after 8 seconds.
- A refusal of the local network shows only after 20 seconds, because macOS gives the same answer while its question is open. The code stays, because Tailscale can still work.
- In the first Session, the page has the practice field. Next opens the last page. A phone that can only watch gets no practice. After a choice on the last page, that page stays. Its card for Wi-Fi has the ready mark only while the Mac listens, has a network and may use the local network.
- Before the first read of the paired devices, the page waits and starts no code. While the setup has no phone yet, Pair Device opens the setup window.
- Done saves the switch for the start with the Mac, on or off. When macOS refuses that, the page stays one time and gives Open Login Items. The next Done ends the setup.
- While the setup is open, Vetro has a Dock icon. After each start its window comes to the front. A second click on the app also shows it.
- A closed window ends the code and its listener. The menu bar has Continue Setup until Done, also after a pairing.
- When Vetro runs outside Applications, the first page moves it there or opens the copy that is there (`apps/HostMac/State/HostAppCopy.swift`). A copy with another signature, or with a file that is lost or changed, does not count, and Vetro does not change it. When that copy has the same name, Vetro moves into the Applications folder of the user.

## Awake

- `holdsMacAwake` holds the Mac awake only with the choice of the owner, power, Sharing and a paired device (`apps/HostMac/Power/HostAwakeHold.swift`).
- The choice is off at first. The last page of the setup has its switch. A Mac with a finished setup gets the offer one time, when a way from outside works.

## Sharing

- `HostSharingSettings.wish` holds the choice of the owner: `notSet`, `on` or `off` (`apps/HostMac/State/HostSharingState.swift`).
- `turnSharingOn` and `turnSharingOff` are the only places that change it (`apps/HostMac/State/HostSessionController+Sharing.swift`). Show the Code and the buttons call them.
- `sharingGoal` is a pure function. It gives `listen`, `keep` or `stop` from the choice, the paired devices, the open setup work and the Session.
- `reconcileSharing` runs one pass at a time. A trigger during a pass causes one more pass.
- The launch, a new choice, new setup work and a removed device each trigger a pass. A network that returns, a failed update and the next try do so too.
- With no paired phone, the Host listens only while the code page of the setup, Pair Device or Remote Access is open. A remote sign-in also keeps the listener until it ends. A Quick Tunnel and a tunnel with a token also keep the listener, because the Host cannot restore them by itself. Their end closes it.
- The pass asks for port 47800, and then for any free port. After a failure it tries again each 10 seconds.
- When the Keychain does not give the device list, the pass keeps the listener as it is and reads the list again.
- A stop ends the sharing at once and does not wait for a pass. From that moment, the Host sends no new picture frame. The same teardown closes the listener.
- A stop keeps the open Pair Device or Remote Access step. A new start on the same page thus listens again.
- A start that ends after a stop finds a new hosting number and closes its listener.
- With sharing off, the sign-in and tunnel buttons are off, and one line says to start sharing.
- When the network returns, the Host starts a saved tunnel again only when its last start failed.
- The Host saves a stop of the tunnel. The tunnel stays off at each later start, until the owner starts it or signs in again.
- An update from the phone starts sharing one time, also before the setup. A later launch then waits for the setup.
- A failed update does not start sharing after a stop by the owner.

## View-Only

- The Host saves the View-Only choice of the owner, so an automatic start does not give control back.
- A missing Accessibility permission forces View-Only and does not change the saved choice.
- When the permission returns with no Session, the saved choice applies again. During a Session, View-Only stays on until the owner turns it off.

## Start and restart

- `VetroKeeper` is a login item helper in `Contents/Library/LoginItems` (`apps/HostKeeper/main.swift`).
- The Mac app holds `run.lock` in its support folder for its whole life. A normal end writes `quit` into it (`apps/HostMac/Keeper/HostRunLock.swift`).
- The lock is a regular file with one name. When a link is in its place, Vetro removes the link and makes a new file. The other file keeps its bytes.
- A free lock with no quit mark means a fault. The helper opens the Mac app at once, then after 5, 15, 30 and 60 seconds (`apps/HostMac/Keeper/HostKeeperPolicy.swift`). There is no last try. Ten minutes with no fault set the wait to 0 again.
- After a quit, the Mac app stays closed. The helper opens it after the next sign-in.
- A helper that starts while the Mac app runs, as after the setup, does not count as a sign-in.
- The helper removes an old quit mark before it opens the Mac app, so a failed start counts as a fault.
- The helper replaces the earlier login item only after macOS allows it. Until then, the earlier item stays.
- Restart Vetro starts the helper with `reopen` and quits. The helper waits for the end of its own Mac app, for 20 seconds at most, and then opens the app in front. When another copy still holds the lock then, it does nothing.
- The helper with `screen-access` reads if a new start has the screen permission, and it ends (`apps/HostMac/Keeper/HostKeeperJob.swift`). Only a clear yes or no counts as an answer.
- The helper with `clear-copy` waits for the end of a pairing ticket, for 10 minutes at most. Then it clears the clipboard, but only when the clipboard still holds the link of that ticket.
- A test with a small app measured 0.1 seconds from the first fault to the new start, and 5.2 seconds from the second one.

## Status line

- `HostConnectStatus` gives one line of at most 60 characters, at most one detail and at most one step (`apps/HostMac/State/HostConnectStatus.swift`). Only a line that starts with "A phone can’t connect" means no connection.
- When a stored Tailscale sign-in ends in 14 days or less, ended, or does not work, the line is not green. A start of Tailscale that needs more than 20 seconds counts as no answer. Try Again ends that start and makes a new one with the same sign-in. Remote Access and the setup then give the same step. It looks at each way: with a tunnel, a phone can still connect from anywhere. The menu bar icon then has a small mark.
- The menu bar panel has at most one blue button. View-Only and Ask show when a phone is paired. Ask also shows when it is on.
- The menu bar panel and the window show the line first (`apps/HostMac/UI/HostConnectStatusView.swift`). A screen that already has the button of the step does not show it again.
- The line reads the permissions and the login item again each time the Mac app becomes active.
- The line does not see a firewall or a router that blocks the phone.

## Acceptance criteria

- Given each set of facts, then the setup shows one page with at most one primary button. A restart, a crash or a removed permission gives the page of the facts, and a finished Mac shows no setup [criterion:SELF-SETUP-1].
- Given Restart Vetro or Quit & Reopen, then the setup window comes back in front on the correct page [criterion:SELF-SETUP-2].
- Given an app outside Applications, then only a copy with the same signature starts [criterion:SELF-MOVE-1].
- Between Sessions, Vetro holds the Mac awake only with a yes of the owner, power, Sharing and a paired device [criterion:SELF-AWAKE-1].
- With sharing on and a paired phone, a launch starts the listener with no click. A stop by the owner stays off after each later launch [criterion:SELF-SHARE-1].
- With no paired phone, the Host listens only while Pair Device or Remote Access is open. A sign-in in progress, a Quick Tunnel and a tunnel with a token keep the listener too [criterion:SELF-SHARE-2].
- The first text of the menu bar panel and of the window says if a phone can connect. It gives at most one step [criterion:SELF-STATUS-1].
- After a fault, the helper opens the Mac app. After a quit, the Mac app stays closed [criterion:SELF-START-1].

## Controls

| Criterion | Control | Automated Test / Command |
|---|---|---|
| SELF-SETUP-1 | `host-setup-page`, `host-setup-rail`, `host-setup-open`, `host-app-place`, `host-app-move` | `apps/HostMacTests/HostSetupPageTests.swift` |
| SELF-SETUP-1 | `host-setup-code`, `host-setup-done`, `host-setup-skip`, `host-setup-texts`, `host-setup-close` | `apps/HostMacTests/HostSetupTests.swift` |
| SELF-SETUP-1 | `host-setup-tailscale`, `host-remote-pages`, `host-local-network`, `host-local-network-news`, `host-setup-login-item`, `host-setup-login-off`, `host-tailscale-cancelled` | `apps/HostMacTests/HostSetupPartsTests.swift` |
| SELF-SETUP-1 | `host-setup-one-primary`, `host-setup-other-code`, `host-setup-no-listener`, `host-setup-home-ready`, `host-pair-network-back` | `apps/HostMacTests/HostSetupAfterwardsTests.swift` |
| SELF-SETUP-2 | `host-setup-later-restart` | `apps/HostMacTests/HostSetupAfterwardsTests.swift` |
| SELF-SETUP-2 | `host-setup-return`, `host-setup-live-check`, `host-setup-place`, `host-setup-window` | `apps/HostMacTests/HostSetupTests.swift` |
| SELF-SETUP-2 | `host-keeper-jobs`, `host-keeper-reopen`, `host-keeper-screen`, `host-keeper-screen-answer` | `apps/HostMacTests/HostSetupPartsTests.swift` |
| SELF-MOVE-1 | `host-app-copy`, `host-app-own`, `host-app-mover`, `host-app-foreign`, `host-app-damaged` | `apps/HostMacTests/HostSetupPartsTests.swift` |
| SELF-AWAKE-1 | `host-awake-rule`, `host-awake-hold`, `host-awake-offer`, `host-awake-power` | `apps/HostMacTests/HostAwakeHoldTests.swift` |
| SELF-SHARE-1 | `host-share-goal`, `host-share-launch`, `host-share-owner-stop`, `host-share-read-retry`, `host-share-view-only`, `host-view-only-returns` | `apps/HostMacTests/HostSharingTests.swift` |
| SELF-SHARE-1 | `host-share-failed-update` | `apps/HostMacTests/HostRemoteUpdateRelaunchTests.swift` |
| SELF-SHARE-1 | `host-cf-network-return`, `host-cf-tunnel-stays-off` | `apps/HostMacTests/HostCloudflareTeardownTests.swift` |
| SELF-SHARE-2 | `host-share-no-device`, `host-share-sign-in`, `host-share-update-resume`, `host-share-same-page` | `apps/HostMacTests/HostSharingTests.swift` |
| SELF-SHARE-2 | `host-share-quick-tunnel` | `apps/HostMacTests/HostTemporaryTunnelTests.swift` |
| SELF-STATUS-1 | `host-status-line`, `host-status-remote`, `host-status-once` | `apps/HostMacTests/HostConnectStatusTests.swift` |
| SELF-STATUS-1 | `host-tailscale-stalled`, `host-tunnel-warning` | `apps/HostMacTests/HostSetupPartsTests.swift` |
| SELF-STATUS-1 | `host-tailscale-retry` | `apps/HostMacTests/HostTailnetRecoveryTests.swift` |
| SELF-SETUP-1 | `local-network-news`, `local-network-handler` | `Tests/NetworkAdaptersTests/LocalNetworkNewsTests.swift` |
| SELF-STATUS-1 | `host-status-first` | `apps/HostMacTests/HostMenuBarTests.swift` |
| SELF-STATUS-1 | `host-status-window` | `apps/HostMacTests/HostSetupTests.swift` |
| SELF-START-1 | `host-keeper-delays`, `host-keeper-quit`, `host-run-lock`, `host-run-lock-child`, `host-login-item` | `apps/HostMacTests/HostKeeperTests.swift` |
| SELF-START-1 | `host-dmg-packaging` | `scripts/verify-host-dmg-packaging.sh` |

## Walk on a real Mac

Use a signed build in the Applications folder. Write down the exact words of macOS and the name in Login Items.

| Step | Action | Expected |
|---|---|---|
| 1 | Open Vetro for Mac. Follow the setup to Done. Pair a phone. | The first line says that a phone can connect. |
| 2 | Restart the Mac and sign in. Do not touch the Mac. | The phone connects in 60 seconds. |
| 3 | Run `kill -9` on `VetroHost`. | The phone connects again in 30 seconds. |
| 4 | Run `kill -9` on `VetroKeeper`. | macOS starts it again. |
| 5 | Click Stop Sharing. Restart and sign in. | The phone cannot connect, and the first line gives Start Sharing. |
| 6 | Click Quit. Wait one minute. | Vetro for Mac stays closed. |
| 7 | Remove the permission in Login Items. Open Vetro for Mac. | The first line gives Open Login Items. |
| 8 | Update from the Mac, and one time from the phone. | One copy runs, and sharing returns. |
| 9 | On a clean Mac, click Allow Screen Recording. Switch on Vetro and choose Later. | The page says that one restart is left. Restart Vetro brings the window back in front. It takes one tiny picture and goes on to the next step. |
| 10 | Do step 9 again and choose Quit & Reopen. | The window comes back in front and goes on in the same way. |
| 11 | Open the app in the disk image. Click Move and Reopen. Do it also with a standard account. | Vetro opens from Applications, and macOS shows no second question about the download. |
| 12 | Click Don't Allow for the local network. | After 20 seconds, the page names Local Network, and its button opens the correct list. |
| 13 | Turn on Stay Awake for Your Phone. Wait longer than the sleep time of the Mac. Then remove the power. | The Mac answers while it has power. On the battery, it sleeps. |

## Open tries

Nobody measured these points on macOS 27.3. The code has a way out for each one.

- Does the running app see a new Screen Recording permission before its restart?
- Does macOS answer `screen-access` of the helper for Vetro for Mac? If not, the page still has Restart Vetro.
- What does the listener report after a refusal of the local network, and does a known phone still connect?
- Does the link to the local network open its list?
- Does the Dock icon come and go without a restart?
