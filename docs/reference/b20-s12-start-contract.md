# B20/S12 Start Contract

This document gives what Vetro opens first and how a Mac opens (`#265`).

## Choices

- Settings, When Vetro Opens has one question: the last Mac, the list, or always the same Mac. The third row shows with 2 Macs, or when the person chose a Mac (`StartChoices` in `apps/ClientApple/State/StartChoice.swift`).
- Start the Same Way is off at first. Its page sets how the finger works and which screen shows.
- Each choice starts with Last Used. The first Session with a Mac uses the default of the device. An iPhone opens in Split View. An iPad opens with the full picture and Touch.
- When This Mac Opens in Mac Details gives one Mac its own finger and its own screen. As in Settings gives the general choice back.
- One sentence below the choices says what the person changed (`StartSentence`). With no change, no sentence shows. When the first Mac has its own start, the sentence uses it. Mac Details shows the sentence of its Mac.
- The phone reads the saved choices before the first screen shows, so an early change deletes nothing.
- With a hardware keyboard, or on an iPhone in landscape, Split View opens with the full picture. The page Start the Same Way says so.

## Each new Session

- The start of the Mac applies to each new Session, and the phone saves the result as the last used screen (`WorkspaceStore.startScreen(isPad:)`).
- An automatic reconnect changes nothing.
- A hardware keyboard opens the full picture on each device. On an iPad, a mouse or a trackpad does the same. The old screen returns when the person removes the hardware, unless they selected Split View or Keyboard in that time.
- Only the app itself reads the connected hardware. A test and a sample screen set it, so they give the same screen on each Mac.

## The Mac that opens first

- When the app goes to the background, the phone keeps the Mac of the open Session. A Session that reconnects counts as open, also with App Lock on. A connection that never became a Session does not count, also while it waits for the network. When all tries failed or the Mac refused, that Mac does not count. A Mac that the person put to sleep does not count, also with a quick Sleep from Siri. End Session keeps no Mac.
- The return to the app removes this mark, and the next launch reads it one time. A crash thus never repeats a connection. Before the launch reads the mark, a short visit to another app does not remove it.
- A launch opens at most one Mac by itself (`WorkspaceStore.openAtStart()`). It uses the launch slot of the widgets, and only when the slot is empty.
- A widget, Siri, a tap, a wake or an open page wins over the start. This holds also while the start waits for its route. A Lock or Sleep control in Control Center uses up the start of this launch, also when the start already waits or connects.
- With App Lock on, the start waits for the unlock. A cancelled Face ID ends it.
- With no plan, the start opens no Mac and no payment page.
- Before a launch dials over Tailscale, it waits at most 3 seconds for the node or for the Mac on the network. Widgets use the same wait. A phone with no Tailscale sign-in does not wait.

## Before the App Store answers

The App Store can need minutes for its answer about the plan. What needs no plan does not wait for it (`WorkspaceStore.startDiscoveryAndLoad()`).

- The network monitor, the search for near Macs, the Tailscale node and the widgets start first. So the state of each Mac is fresh.
- The automatic start, each connection and Wake Mac wait for the answer. After 3 seconds, one sentence says why (`PlanWait`). It shows on the first screen and in Connection Check, and VoiceOver reads it one time. With no such wait, no sentence shows.
- A widget runs at once, and its connection asks for the plan as a tap does. So a later tap replaces it, and a widget of a group with two or more Macs filters the list with no wait.
- A widget, a connection, a wake or a cancelled Face ID uses up the automatic start, also before the answer.
- No control proves the moment of the search for near Macs, because a test starts no real search.
- Before the first answer, no function says that it needs a plan, and Settings says Checking in place of No Plan. A tap asks the App Store again.

## End of a Pairing

The phone deletes the screen, the own start and the Mac Icon of this Mac. When this Mac was the first choice, Last Used returns.

## Limits

- The choices stay on this device.
- No person set a start and opened Vetro 3 times on a real device yet.

## Acceptance criteria

- Given each choice and each last screen, then a Mac opens with 1 exact screen [criterion:START-1].
- Given a set start, then it applies to each new Session, and one Mac can have its own [criterion:START-2].
- Given a set of choices that differs from the default, then 1 sentence says what happens at the next start. The default shows 0 sentences [criterion:START-3].
- Given a Mac that the person left open, then the next launch opens it 1 time [criterion:START-4].
- Given a widget, an open page, App Lock or no plan, then the start never wins [criterion:START-5].
- Given a removed Pairing, then 0 stored values of this Mac stay [criterion:START-6].
- Given a slow App Store, then the network, the near Macs and each state come first, and 0 Macs open before the answer. After 3 seconds, 1 sentence says why Vetro waits [criterion:START-7].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| START-1 | `start-setup-table`, `start-hardware-full` | `apps/ClientAppleTests/StartTests.swift` |
| START-2 | `start-every-session`, `start-reconnect-keeps`, `start-early-change` | `apps/ClientAppleTests/StartTests.swift` |
| START-3 | `start-sentence-table` | `apps/ClientAppleTests/StartTests.swift` |
| START-3 | `start-page-says` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| START-4 | `start-never-opened`, `start-after-sleep` | `apps/ClientAppleTests/StartTests+Launch.swift` |
| START-4 | `start-open-left-mac`, `start-reconnect-counts`, `start-ended-tries`, `start-waits-for-route`, `start-launch-waits` | `apps/ClientAppleTests/StartTests.swift` |
| START-4 | `start-returns-while-away`, `start-first-dial-waits`, `start-first-dial-ends`, `start-first-dial-opens` | `apps/ClientAppleTests/ClientSessionEndCardTests.swift` |
| START-5 | `start-late-quick-action` | `apps/ClientAppleTests/StartTests+Launch.swift` |
| START-4 | `fallback-sleep-forgets` | `apps/ClientAppleTests/PhonePowerRequestTests.swift` |
| START-5 | `start-widget-wins` | `apps/ClientAppleTests/StartTests.swift` |
| START-6 | `start-forget-mac` | `apps/ClientAppleTests/StartTests.swift` |
| START-7 | `start-before-plan`, `start-plan-wait`, `start-plan-group`, `start-plan-newer-tap`, `start-plan-face-id`, `start-plan-wake`, `start-plan-mark` | `apps/ClientAppleTests/PlanWaitTests.swift` |

`formal/StartChoice.tla` holds the mark, the lock, the widget and the launch.
