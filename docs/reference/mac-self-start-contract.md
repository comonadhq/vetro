# Vetro for Mac Self-Start Contract

This document gives the rules for the start, the sharing and the status line of Vetro for Mac (`#261`, ADR 0016).

## Sharing

- `HostSharingSettings.wish` holds the choice of the owner: `notSet`, `on` or `off` (`apps/HostMac/State/HostSharingState.swift`).
- `turnSharingOn` and `turnSharingOff` are the only places that change it (`apps/HostMac/State/HostSessionController+Sharing.swift`). The setup screen and the buttons call them.
- `sharingGoal` is a pure function. It gives `listen`, `keep` or `stop` from the choice, the paired devices, the open setup work and the Session.
- `reconcileSharing` runs one pass at a time. A trigger during a pass causes one more pass.
- The launch, a new choice, new setup work and a removed device each trigger a pass. A network that returns, a failed update and the next try do so too.
- With no paired phone, the Host listens only while Pair Device or Remote Access is open, or while a remote sign-in is in progress. A Quick Tunnel and a tunnel with a token also keep the listener, because the Host cannot restore them by itself. Their end closes it.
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
- A test with a small app measured 0.1 seconds from the first fault to the new start, and 5.2 seconds from the second one.

## Status line

- `HostConnectStatus` gives one line and at most one step (`apps/HostMac/State/HostConnectStatus.swift`). Only a line that starts with "A phone cannot connect" means no connection.
- The menu bar panel and the window show the line first (`apps/HostMac/UI/HostConnectStatusView.swift`). A screen that already has the button of the step does not show it again.
- The line reads the permissions and the login item again each time the Mac app becomes active.
- The line does not see a firewall or a router that blocks the phone.

## Acceptance criteria

- The setup shows Start With the Mac and Share by Itself, both on, before each other screen. It explains the prompt of macOS and the sign-in after a restart [criterion:SELF-SETUP-1].
- With sharing on and a paired phone, a launch starts the listener with no click. A stop by the owner stays off after each later launch [criterion:SELF-SHARE-1].
- With no paired phone, the Host listens only while Pair Device or Remote Access is open. A sign-in in progress, a Quick Tunnel and a tunnel with a token keep the listener too [criterion:SELF-SHARE-2].
- The first text of the menu bar panel and of the window says if a phone can connect. It gives at most one step [criterion:SELF-STATUS-1].
- After a fault, the helper opens the Mac app. After a quit, the Mac app stays closed [criterion:SELF-START-1].

## Controls

| Criterion | Control | Automated Test / Command |
|---|---|---|
| SELF-SETUP-1 | `host-setup-screen`, `host-setup-confirm`, `host-setup-defaults` | `apps/HostMacTests/HostSetupViewTests.swift` |
| SELF-SHARE-1 | `host-share-goal`, `host-share-launch`, `host-share-owner-stop`, `host-share-read-retry`, `host-share-view-only`, `host-view-only-returns` | `apps/HostMacTests/HostSharingTests.swift` |
| SELF-SHARE-1 | `host-share-failed-update` | `apps/HostMacTests/HostRemoteUpdateRelaunchTests.swift` |
| SELF-SHARE-1 | `host-cf-network-return`, `host-cf-tunnel-stays-off` | `apps/HostMacTests/HostCloudflareTeardownTests.swift` |
| SELF-SHARE-2 | `host-share-no-device`, `host-share-sign-in`, `host-share-update-resume`, `host-share-same-page` | `apps/HostMacTests/HostSharingTests.swift` |
| SELF-SHARE-2 | `host-share-quick-tunnel` | `apps/HostMacTests/HostTemporaryTunnelTests.swift` |
| SELF-STATUS-1 | `host-status-line` | `apps/HostMacTests/HostConnectStatusTests.swift` |
| SELF-STATUS-1 | `host-status-first` | `apps/HostMacTests/HostMenuBarTests.swift` |
| SELF-STATUS-1 | `host-status-window` | `apps/HostMacTests/HostSetupViewTests.swift` |
| SELF-START-1 | `host-keeper-delays`, `host-keeper-quit`, `host-run-lock`, `host-run-lock-child`, `host-login-item` | `apps/HostMacTests/HostKeeperTests.swift` |
| SELF-START-1 | `host-dmg-packaging` | `scripts/verify-host-dmg-packaging.sh` |

## Walk on a real Mac

Use a signed build in the Applications folder. Write down the exact words of macOS and the name in Login Items.

| Step | Action | Expected |
|---|---|---|
| 1 | Open Vetro for Mac. Confirm the setup with both switches on. Pair a phone. | The first line says that a phone can connect. |
| 2 | Restart the Mac and sign in. Do not touch the Mac. | The phone connects in 60 seconds. |
| 3 | Run `kill -9` on `VetroHost`. | The phone connects again in 30 seconds. |
| 4 | Run `kill -9` on `VetroKeeper`. | macOS starts it again. |
| 5 | Click Stop Sharing. Restart and sign in. | The phone cannot connect, and the first line gives Start Sharing. |
| 6 | Click Quit. Wait one minute. | Vetro for Mac stays closed. |
| 7 | Remove the permission in Login Items. Open Vetro for Mac. | The first line gives Open Login Items. |
| 8 | Update from the Mac, and one time from the phone. | One copy runs, and sharing returns. |
