# B20/S5 Only This Display Contract

This document gives the rules of `Only This Display` (`#242`). It moves all Mac windows to the device, and it gives the old layout back after each end.
`docs/reference/b20-s2-device-display-contract.md` holds the Vetro Display itself.

## State

- The function is off in each build. Only the key `uk.co.comonad.vetro.host.onlyThisDisplay` in the defaults of the Mac app turns it on.
- With no key, the Host does not offer feature bit 32, and the Client shows no switch.
- One report on a real Mac decides if the key goes away. When the layout does not return after `kill -9`, the function goes away.

## Layout

- Each Mac screen becomes a mirror of the Vetro Display. The windows then have only one place to go. The Mac screens show the same picture, so a person near the Mac sees it too.
- The Host does not change the screens itself. The program `VetroKeeper` does it as a second process with the arguments `only-this-display <displayID>` (`Sources/VirtualDisplayRuntime/Helper/OnlyThisDisplayHelper.swift`).
- The helper uses the display change that macOS keeps only for the life of a program. The lint rule `app_only_display_change` refuses the two changes that live longer.
- A pipe connects the two programs. macOS closes it at each end of the Host, also after a crash. The helper then asks macOS for the saved layout of the user and ends.
- The helper ignores a write to a closed pipe, and it leaves the process group of the Host. Without this, the end of the Host can also end the helper.
- `OnlyThisDisplayDriver` wraps the display driver. It closes the pipe before each release of the Vetro Display and waits for the return.
- The Host waits 3 seconds for a start and 300 ms for a return. It never ends the helper by force.

## Rules of the helper

- It acts only after two equal reads of the screens.
- It asks for each screen one time for each connection and each size of the Vetro Display. A new screen joins, and a screen that goes away needs no action.
- When a person at the Mac ends the mirror, the helper ends. It does not start the mirror again.
- When the Vetro Display goes away or mirrors a Mac screen, the helper ends.

## Messages

- Tag 89 (`setOnlyThisDisplay`) goes from the Client to the Host with a request ID and one Bool. The answer is `surfaceChanged` with the same ID.
- Tag 90 (`onlyThisDisplayState`) goes from the Host to the Client with one Bool. It comes after each end, and before the answer when the Host tries the change. The last one is the truth.
- `On` needs the Vetro Display and the input. View-Only and a stop at the Mac refuse it, also when they come during the start. `Off` always works.
- When the Mac keeps its screens, the answer has the reason `modeApplyRejected`. A stop at the Mac gives `captureFailed`, also when it comes during the start.

## Client

- The switch is in the last card of Windows (`docs/reference/b20-s8-function-homes-contract.md`). With no feature bit 32, Windows and the search do not show it.
- With no Vetro Display, the switch is dim and gives the reason. View-Only and a stop at the Mac do the same, but `Off` always works.
- A refusal says: "Your Mac kept its own screens. Try again."
- Each Session starts with the function off, so a fault cannot repeat itself.

## Formal model

- `formal/OnlyThisDisplay.tla` has the Host, the pipe, the helper, the screens and a person at the Mac. After each end of the Host, the screens get their own layout back.

## Acceptance criteria

- Given the function on, then each Mac screen mirrors the Vetro Display, and a person at the Mac can end it [criterion:ONLY-RULE-1].
- Given any end of the Host, the Session or the Vetro Display, then the old layout returns. At each end that the Host controls, the pipe closes before the Vetro Display goes away [criterion:ONLY-RETURN-1].
- Given a phone or a Mac without the function, then no message of it goes out and no switch shows [criterion:ONLY-OFFER-1].
- Given a tap on the switch, then the picture starts on the Vetro Display. When the Mac keeps its screens, the phone says so [criterion:ONLY-SWITCH-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| ONLY-RULE-1 | `only-display-rule`, `only-display-refused`, `only-display-random` | `Tests/VirtualDisplayRuntimeTests/OnlyThisDisplayRuleTests.swift` |
| ONLY-RETURN-1 | `only-display-pipe`, `only-display-no-start`, `only-display-self-end`, `only-display-slow` | `Tests/VirtualDisplayRuntimeTests/MacScreensHoldTests.swift` |
| ONLY-RETURN-1 | `only-display-kill` | `Tests/VirtualDisplayRuntimeTests/OnlyThisDisplayRuleTests.swift` |
| ONLY-RETURN-1 | `only-display-order`, `only-display-off`, `only-display-live`, `only-display-race`, `only-display-hold-end`, `only-display-release-waits` | `Tests/VirtualDisplayRuntimeTests/OnlyThisDisplayDriverTests.swift` |
| ONLY-RETURN-1 | `only-probe-verdict`, `only-probe-layout`, `only-probe-permission` | `Tests/VirtualDisplayRuntimeTests/ProbeVerdictTests.swift` |
| ONLY-RETURN-1 | `host-only-display-ends` | `apps/HostMacTests/HostOnlyThisDisplayTests.swift` |
| ONLY-OFFER-1 | `only-display-bytes`, `only-display-direction` | `Tests/CoreProtocolTests/OnlyThisDisplayProtocolTests.swift` |
| ONLY-OFFER-1 | `host-only-off`, `host-only-display-gate` | `apps/HostMacTests/HostOnlyThisDisplayTests.swift` |
| ONLY-OFFER-1 | `client-only-display-offer` | `apps/ClientAppleTests/ClientOnlyThisDisplayTests.swift` |
| ONLY-SWITCH-1 | `host-only-display-on`, `host-only-display-refused`, `host-only-display-view-only`, `host-only-display-late-view-only`, `host-only-display-late-stop`, `host-only-display-own-end` | `apps/HostMacTests/HostOnlyThisDisplayTests.swift` |
| ONLY-SWITCH-1 | `client-only-display-switch`, `client-only-display-refused`, `client-only-display-off` | `apps/ClientAppleTests/ClientOnlyThisDisplayTests.swift` |

## Report of the owner

The report changes the screens of the Mac for a short time. Save your work first. To recover, close Terminal and wait 20 seconds. If the screens do not return, log out.

1. Quit Vetro for Mac.
2. Run `./scripts/probe-only-this-display.sh`. It only reads the layout.
3. Run `./scripts/probe-only-this-display.sh --change-displays` on a Mac with one screen. Repeat it on a Mac with two screens.
4. Copy the last line of each run into the table.
5. Run `defaults write uk.co.comonad.vetro.host uk.co.comonad.vetro.host.onlyThisDisplay -bool YES` and open Vetro for Mac.
6. Connect a phone, turn on Vetro Display and then `Only This Display`. All windows must move to the phone.
7. Run `kill -9` on `VetroHost`. The screens must return in 10 seconds.
8. Repeat step 7 with Quit, with a closed lid and with the end of the Session.

| Mac | macOS | Screens | Last line of the report | Step 7 |
|---|---|---|---|---|

## Limits

- Nobody ran the report on a real Mac yet.
- `kill -9` of the helper leaves only macOS to return the layout.
- When the Host hangs, the mirror stays until the person forces the app to quit.
- macOS decides where the windows go after the return.
