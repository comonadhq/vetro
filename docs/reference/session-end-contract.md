# Why a Session stops, and what to do next

This contract gives the facts of issue #238. The Client names the reason when the Mac takes no input, and when a Session ends.
`docs/reference/b20-s1-screen-models-contract.md` holds the reasons that stop input.

## What the Host sends

- The Host sends `revokeSession` with a reason before each end that it knows. A sleep gives `hostSleeping`, and a stop of the sharing gives `hostStopped`.
- A quit gives `hostQuit`. A quit that installs an update gives `hostUpdating`. A quit before the welcome gives `hostStopped`, because the Client does not know the features of the Host yet.
- `SystemSleepObserver` asks macOS for the notice before each sleep, also when a closed lid or the Apple menu starts it (`apps/HostMac/Power/HostSystemSleep.swift`). macOS waits until the Host allows the sleep.
- The Host allows the sleep after the message is out, and after 2 seconds at the latest (`SystemSleepObserver.messageLimit`). It never refuses a sleep.
- The limit does not run on the main thread. A notice that the main thread gets after the limit ends no Session, because the Mac is awake again.
- The Host asks for this notice only while it shares.
- A quit first refuses each new power request. Then it sends the reason, and after that the tunnel stops. So a Client on a Cloudflare address gets the reason.
- `hostQuit` needs feature bit 22. An older Client gets `hostStopped`.
- A crash, a power loss and a lost network send nothing.

## What the Client says

- `SessionEnd` holds each end that the Mac tells, its sentence, its one next step and its button (`apps/ClientApple/State/SessionEnd.swift`).
- A failed connection gives the Mac name and the text of `ConnectionProblem` (`docs/reference/b20-s13-problem-texts-contract.md`). So the card, Connection Check and Mac Details use the same words. The raw error goes only to Diagnostics.
- The card offers Connect Again only when a new try can work. A refusal, a sign-in, a new pairing or an update gives no button.
- `WorkspaceStore.endedSession` holds the last end. The first screen shows it in a card until the person connects or gets another message. The card of a sleep also goes away when the Mac is awake again. The card of a sign-in goes away after the sign-in.
- An end with a reason starts no reconnect.
- An end with no reason starts the reconnect. The card shows only when all tries fail, and it says that the connection failed.
- During a reconnection, the first screen shows a card with Cancel. When this device has no network, the card says so. Each row then shows only "No Network", and VoiceOver reads the full sentence. The Client connects again when the network returns.
- When the connection stops after the person asked for the sleep, the Client says that the Mac went to sleep. A quick Sleep from a widget or from Siri gives the same card.
- When App Lock stops the tries, the card stays and says that the connection failed.
- When Connect Again fails, the card gives the new cause.
- The Client shows no internal error for an ended Session.

## Wake

- The card offers Wake Mac when the Client has the network address of the Mac, the permission of Apple and a local network.
- With no local network, the step says to join the network of the Mac. With no address, no permission or only an address for remote access, it says to wake the Mac at the Mac.

## A locked Mac

- `LockedMacStep` holds the next step for a locked Mac (`apps/ClientApple/UI/InputBlockBannerView.swift`).
- An iPhone with Remote Unlock shows Unlock. With Remote Unlock off, the step names the setting on the Mac. With no saved password, it says to set up Remote Unlock again there.
- During View-Only, and with an older Host, the step says to unlock the Mac at the Mac.
- An iPad says that the unlock needs an iPhone.
- The Mac app calls the setting Remote Unlock, as the Client does.

## Acceptance criteria

- Given a sleep, a stop of the sharing or a quit, then the Client gets the reason before the connection closes. After Quit, the Mac runs 0 new power requests [criterion:END-HOST-1].
- Given a sleep, then the Mac waits for the message for 2 seconds at most. An idle question of macOS gets an answer at once [criterion:END-HOST-2].
- Given an ended Session, then the Client shows one sentence, one next step and no internal error [criterion:END-CLIENT-1].
- Given a sleeping Mac, then the Client offers Wake only where it can work, and the widget shows the sleep [criterion:END-CLIENT-2].
- Given a lost connection, then the Client reconnects first. It names the network when the tries fail or when this device has no network [criterion:END-CLIENT-3].
- Given a locked Mac, then the Client names Unlock, the setting on the Mac or the need for an iPhone [criterion:END-LOCK-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| END-HOST-1 | `host-end-reason`, `host-quit-older-phone`, `host-quit-before-welcome`, `host-quit-power` | `apps/HostMacTests/HostSessionEndTests.swift` |
| END-HOST-1 | `host-cf-quit-reason` | `apps/HostMacTests/HostCloudflareTeardownTests.swift` |
| END-HOST-1 | `quit-reason-wire` | `Tests/CoreProtocolTests/PowerAndResourcesProtocolTests.swift` |
| END-HOST-2 | `host-sleep-order`, `host-sleep-limit`, `host-sleep-late`, `host-sleep-observer-life` | `apps/HostMacTests/HostSessionEndTests.swift` |
| END-CLIENT-1 | `client-end-reasons`, `client-end-unreadable`, `client-end-card` | `apps/ClientAppleTests/ClientSessionEndTests.swift` |
| END-CLIENT-1 | `client-end-own-causes`, `client-end-retry`, `client-end-connect-again`, `client-end-app-lock`, `client-end-update`, `client-end-largest-text`, `client-end-card-closes`, `client-end-newer-state` | `apps/ClientAppleTests/ClientSessionEndEdgeTests.swift` |
| END-CLIENT-2 | `client-end-widget`, `client-end-own-sleep` | `apps/ClientAppleTests/ClientSessionEndTests.swift` |
| END-CLIENT-2 | `client-end-wake`, `client-end-wake-live`, `client-end-wake-run`, `client-end-asleep-tap` | `apps/ClientAppleTests/ClientSessionEndEdgeTests.swift` |
| END-CLIENT-2 | `client-end-quick-sleep` | `apps/ClientAppleTests/QuickSleepReconnectTests.swift` |
| END-CLIENT-3 | `client-end-network`, `client-end-offline` | `apps/ClientAppleTests/ClientSessionEndTests.swift` |
| END-CLIENT-3 | `client-end-network-rows` | `apps/ClientAppleTests/ClientSessionEndEdgeTests.swift` |
| END-LOCK-1 | `client-locked-step`, `client-locked-words` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
