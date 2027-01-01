# Why a Session stops, and what to do next

This contract gives the facts of issue #238. The Client names the reason when the Mac takes no input, and when a Session ends.
`docs/reference/b20-s1-screen-models-contract.md` holds the reasons that stop input.

## What the Host sends

- The Host sends `revokeSession` with a reason before a sleep, a stop of the sharing, a quit, an update and the removal of the device. A sleep gives `hostSleeping`, and a stop of the sharing gives `hostStopped`.
- A quit gives `hostQuit`. A quit that installs an update gives `hostUpdating`. A quit before the welcome gives `hostStopped`, because the Client does not know the features of the Host yet.
- `SystemSleepObserver` asks macOS for the notice before each sleep, also when a closed lid or the Apple menu starts it (`apps/HostMac/Power/HostSystemSleep.swift`). macOS waits until the Host allows the sleep.
- The Host allows the sleep after the message is out, and after 2 seconds at the latest (`SystemSleepObserver.messageLimit`). It never refuses a sleep.
- The limit does not run on the main thread. A notice that the main thread gets after the limit ends no Session, because the Mac is awake again.
- From the notice on, the Host refuses each new Session with `hostSleeping`. It also ends a Session that only `HostSessionArbiter` knows. While the reason goes to the active device, another device can get the answer that the Mac is busy.
- The Host accepts Sessions again at the wake, and after 30 seconds when no sleep follows (`HostPowerServices.sleepNoticeLife`).
- A wake with a closed lid can give no message. Then two clocks show that the Mac slept, because only one of them runs during a sleep (`SleepNotice`).
- A pairing that ends after the notice still shows as done in Pair Device.
- The Host asks for this notice only while it shares.
- A quit first refuses each new power request. Then it sends the reason, and after that the tunnel stops. So a Client on a Cloudflare address gets the reason.
- `hostQuit` needs feature bit 22. An older Client gets `hostStopped`.
- A crash, a power loss and a lost network send nothing. A tunnel that stops and a Session with no first message also get no reason. The same is true for a connection that a new one replaces, and for a device that a new Tailscale rule refuses. The Client then tries its other routes.

## What the Client says

- `SessionEnd` holds each end that the Mac tells, its sentence, its one next step and its button (`apps/ClientApple/State/SessionEnd.swift`).
- A failed connection gives the Mac name and the text of `ConnectionProblem` (`docs/reference/b20-s13-problem-texts-contract.md`). The card uses the words of Mac Details, with 2 exceptions. A silent Mac with a problem in Tailscale gives the line of Tailscale. A Cloudflare sign-in gives a line for its button. No card shows an address. The raw error goes only to Diagnostics.
- Each card has one button for its step (`SessionEnd.card(macName:wake:reach:)`). The buttons are Wake Mac, Connect Again, Scan the Code, Cloudflare Sign-In and the steps of Tailscale.
- After a step at the Mac, such as a wake, an update or Turn On, the button is Connect Again.
- Only 2 answers give no button: another Mac at the address, and a Quick Tunnel that ended. Both come before the encrypted channel, so the text gives the steps.
- Scan the Code shows only after a refusal inside the encrypted channel, or when this device has no address for the Mac.
- A step of Tailscale shows only for a Mac that gives no answer and has no own Cloudflare address. Then no second card about Tailscale shows for this Mac.
- In one column, the card is in the card of its Mac (`docs/reference/b20-s15-ipad-first-screen-contract.md`).
- `WorkspaceStore.endedSession` holds the last end. The first screen shows it in a card until the person connects or gets another message. When a check proves that the Mac answers, the card goes away. Only a card that holds an answer of the Mac stays, for example when another device controls the Mac. The card of a sign-in, or of a refusal by Cloudflare, goes away after the sign-in.
- On cellular, a Mac with only a local address shows its away card in place of the card of a failed connection (`docs/reference/b20-s10-first-screen-macs-contract.md`).
- An end with a reason starts no reconnect, except an update of the Mac app.
- An end with no reason starts the reconnect. The card shows when all tries fail, when the Mac refuses, or after Cancel. When all tries fail, it gives the cause of the last one.
- After all tries fail, the card says that Vetro tries again when the network changes. This happens only while the card is on the screen. The close button, another message and the background end it. A lost network leaves the card on the screen. When all tries fail or the Mac refuses while Vetro is not active, the Mac does not count as left open (`docs/reference/b20-s12-start-contract.md`).
- Each card has a close button. This is also true for the card of a problem that belongs to no Mac.
- During a reconnection, the last screen of the Session stays as a blur (`docs/reference/privacy-level-contract.md`). One card names the ways that Vetro tries. After 10 seconds, it says that Vetro still looks and that the windows on the Mac stay open. Show My Macs opens the list, and the tries go on.
- When the reconnection ends in a Session, the tools, the zoom and the view are the same as before. The gamepad stays too, with no part pressed, also after Show My Macs. A Mac that the person chose during the wait starts a new Session. It opens with its own view, zoom, keyboard and shortcut keys, and then the function or the window that the person chose. When all tries fail, the list shows with the card of the end.
- On the list, a reconnection has a card with Cancel. Only Diagnostics shows the count of the tries. When this device has no network, each card says so. Each row then shows only "No Network", and VoiceOver reads the full sentence. The Client connects again when the network returns. From then on, no row says that the network is missing.
- When this device has no network, a tap on a Mac tries it one time. After the failure, the same wait starts with the same card. Vetro connects when the network returns, also when it returns while the failed connection still closes. While Vetro is not active, this first connection waits for the return of the person, for example from the Settings app. The background ends a first connection that already runs, and its card stays (`WorkspaceStore.returnsToAVisit`).
- When the connection stops after the person asked for the sleep, the Client says that the Mac went to sleep. A quick Sleep from a widget or from Siri that ends a reconnection gives the same card when the Mac confirms it. With no confirmation, the text says so. A confirmed Sleep also replaces an older card of that Mac, and the text of an older quick action to that Mac. In all other cases, only the row says Asleep. No notice of a quick action to that Mac replaces the card of the sleep.
- When App Lock stops the tries, the card stays and says that the connection failed.
- When Connect Again fails, the card gives the new cause.
- When a Session ends, `SessionEnd.lastWordOfTheMac` gives the state of the Mac. The row of the Mac and the widget show this state (`docs/reference/b20-s10-first-screen-macs-contract.md`).
- A connection that fails counts as a check of the Mac, with the same rules. So the card and the row agree. A state that arrives during the attempt stays.
- A refusal by Tailscale has no signature of the Mac. The card gives its text, but it changes no known state of the Mac. At a local address, the refusal counts as no answer. A refusal by a Quick Tunnel also counts as no answer.
- A Mac that goes to sleep can refuse a tap. Then the card and the row both say so, and the order of the rows stays.
- When the phone knows that the Mac sleeps, a connection that fails keeps the card of the sleep. A device with no network waits for the network.
- The Client shows no internal error for an ended Session.

## Wake

- The card offers Wake Mac when the Client has the network address of the Mac, the permission of Apple and a local network.
- With no local network, the step says to join the network of the Mac.
- With no address, no permission or only an address for remote access, the step says to press a key on the Mac. It also names Stay Awake for Your Phone, the switch in Vetro on the Mac (ADR 0036).
- In these 2 cases, the button is Connect Again. The card promises no wake.

## A locked Mac

- `LockedMacStep` holds the next step for a locked Mac (`apps/ClientApple/UI/InputBlockBannerView.swift`).
- The panel of a blocked Mac names the Mac and shows the step until the lock ends (`b20-s1-screen-models-contract.md`). End Session is below the step.
- The setting has one name on the phone and on the Mac: Unlock With iPhone.
- An iPhone shows Unlock when the setting is on. After a failed unlock, the panel says that the Mac is still locked and gives the reason. The button Unlock stays.
- With the setting off, the step says to turn it on at the next visit to the Mac. With no saved password, it says to set it up again there.
- During View-Only, and with an older Host, the step says to unlock the Mac at the Mac.
- An iPad says that the unlock needs an iPhone.

## Formal model

- `formal/SessionEnd.tla` has one Session, one end of the Mac side and a link that can fail at each point.
- The Mac goes only after the message or after the limit. An end with a reason starts no reconnect, and the card names only a reason that arrived.
- `formal/SessionCard.tla` has the card, the held place with its picture, the background, two changes of the network and the sleep notice. After all tries fail, only a card on the screen starts a new try. After the notice, each Session gets the reason. The model has no slow link, so it does not show a message that comes too late.

## Acceptance criteria

- Given a sleep, a stop of the sharing or a quit, then the Client gets the reason before the connection closes. After Quit, the Mac runs 0 new power requests [criterion:END-HOST-1].
- Given a sleep, then the Mac waits for the message for 2 seconds at most. An idle question of macOS gets an answer at once [criterion:END-HOST-2].
- Given an ended Session, then the Client shows one sentence, one next step with its button and no internal error. Another Mac at the address and an ended Quick Tunnel give no button [criterion:END-CLIENT-1].
- Given a sleeping Mac, then the Client offers Wake only where it can work, and Connect Again in each other case. The widget shows the sleep [criterion:END-CLIENT-2].
- Given a lost connection, then the Client reconnects first. It gives the cause when the tries fail, and it names the network when this device has none [criterion:END-CLIENT-3].
- Given a lost connection, then the page of the Session stays as a blur through the gap, the tries and a missing network. It returns with the same tools [criterion:END-PLACE-1].
- Given the last failed try, End Session, App Lock or Show My Macs, then no held picture stays [criterion:END-PLACE-2].
- Given a locked Mac, then the Client names Unlock, the setting on the Mac or the need for an iPhone. After a failed unlock it gives the reason beside the button [criterion:END-LOCK-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| END-HOST-1 | `host-end-reason`, `host-sleep-new-session`, `host-sleep-held-session`, `host-sleep-pairing`, `host-quit-older-phone`, `host-quit-before-welcome`, `host-quit-power` | `apps/HostMacTests/HostSessionEndTests.swift` |
| END-HOST-1 | `host-cf-quit-reason` | `apps/HostMacTests/HostCloudflareTeardownTests.swift` |
| END-HOST-1 | `quit-reason-wire` | `Tests/CoreProtocolTests/PowerAndResourcesProtocolTests.swift` |
| END-HOST-2 | `host-sleep-order`, `host-sleep-limit`, `host-sleep-late`, `host-sleep-accepts-again`, `host-sleep-quiet-wake`, `host-sleep-observer-life` | `apps/HostMacTests/HostSessionEndTests.swift` |
| END-CLIENT-1 | `client-end-reasons`, `client-end-unreadable` | `apps/ClientAppleTests/ClientSessionEndTests.swift` |
| END-CLIENT-1 | `client-end-own-causes`, `client-end-retry`, `client-end-connect-again`, `client-end-app-lock`, `client-end-update`, `client-end-largest-text`, `client-end-card-closes`, `client-end-newer-state` | `apps/ClientAppleTests/ClientSessionEndEdgeTests.swift` |
| END-CLIENT-1 | `client-end-card-answer` | `apps/ClientAppleTests/ClientSessionEndCardTests.swift` |
| END-CLIENT-1 | `client-end-one-step`, `client-end-silent-address`, `client-end-no-button`, `client-end-scan-code`, `client-end-tailscale-step`, `problem-card-closes` | `apps/ClientAppleTests/EndCardTests.swift` |
| END-CLIENT-2 | `client-end-widget`, `client-end-own-sleep` | `apps/ClientAppleTests/ClientSessionEndTests.swift` |
| END-CLIENT-2 | `client-end-wake`, `client-end-wake-live`, `client-end-wake-run`, `client-end-asleep-tap` | `apps/ClientAppleTests/ClientSessionEndEdgeTests.swift` |
| END-CLIENT-2 | `client-end-refused-tap` | `apps/ClientAppleTests/ClientSessionEndCardTests.swift` |
| END-CLIENT-2 | `client-end-quick-sleep` | `apps/ClientAppleTests/QuickSleepReconnectTests.swift` |
| END-CLIENT-2 | `confirmed-sleep-wins`, `confirmed-sleep-ends-text` | `apps/ClientAppleTests/QuickSleepMacStateTests.swift` |
| END-PLACE-1 | `session-page-table`, `held-place-gap`, `held-place-offline`, `held-place-message`, `held-arrival`, `held-words`, `reconnect-no-countdown` | `apps/ClientAppleTests/HeldMacTests.swift` |
| END-PLACE-1 | `held-voiceover` | `apps/ClientAppleUITests/VoiceOverUITests.swift` |
| END-PLACE-1 | `held-show-macs` | `apps/ClientAppleUITests/FirstRunUITests.swift` |
| END-PLACE-1 | `return-own-setup`, `return-new-session`, `return-wanted-place`, `return-fit-view`, `return-gamepad` | `apps/ClientAppleTests/ReturnToTheMacTests.swift` |
| END-PLACE-1 | `return-own-keyboard` | `apps/ClientAppleTests/AutomaticKeyboardWaitTests.swift` |
| END-PLACE-2 | `held-place-ends`, `held-place-locked`, `held-picture-background` | `apps/ClientAppleTests/HeldMacTests.swift` |
| END-CLIENT-3 | `client-end-network`, `client-end-offline` | `apps/ClientAppleTests/ClientSessionEndTests.swift` |
| END-CLIENT-3 | `client-end-network-rows` | `apps/ClientAppleTests/ClientSessionEndEdgeTests.swift` |
| END-CLIENT-3 | `client-end-network-returns` | `apps/ClientAppleTests/ClientSessionEndCardTests.swift` |
| END-CLIENT-3 | `client-end-card-stops`, `client-end-background-tries`, `client-end-card-tries`, `client-end-offline-tap`, `client-end-network-at-close`, `client-end-network-in-dial`, `client-end-refused-in-dial` | `apps/ClientAppleTests/ClientSessionEndCardTests.swift` |
| END-LOCK-1 | `client-locked-step` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
| END-LOCK-1 | `lock-panel-result` | `apps/ClientAppleTests/ClientBiometricUnlockTests.swift` |

## Walk with real devices

1. Connect an iPhone over the home network. Close the lid of the Mac. The iPhone must say that the Mac went to sleep, and Wake Mac must wake it.
2. Connect again. Quit Vetro on the Mac. The iPhone must say that Vetro closed.
3. Connect again. Turn off Wi-Fi on the iPhone with no cellular data. The iPhone must say that it has no network. Turn on Wi-Fi, and the Session must return.
4. Lock the Mac with Unlock With iPhone off. Read the step on an iPhone and on an iPad.
5. Repeat step 1 over a Cloudflare address.
