# Accessibility on macOS 27.3

This contract gives the facts of issue #258. Vetro for Mac needs the control of all apps. macOS 27.3 also lets a person permit only some apps.

## What macOS does

The facts have three sources:

- the header `AXUIElement.h` of the macOS 27.3 SDK,
- the English texts of System Settings in build 26C62,
- the notice of Apple of 16 November 2026.

The facts are these:

- The old list has the name `System & App Protection Override`. The link `Privacy_Accessibility` stays the same. A second list has the name `Accessibility`. It shows only apps for assistive use, so Vetro for Mac is never there.
- For a new app, macOS shows no question. A request only puts the app below `Recently Requested` in that list.
- To add an app, a person chooses `Override System Protections` for all apps, or `Choose Apps` for only some apps.
- `AXIsProcessTrusted()` is true for all apps and also for only some apps. macOS then drops the keys and taps for each other app and reports no error.
- An earlier permission stays in effect, says Apple.
- The texts of System Settings have a page with a strong warning. It lists what the app can do before a person allows all apps. The texts do not prove the order of its lines.

## What Vetro for Mac does

- `SystemAccessibilityPermissionChecker` asks macOS about all apps or about one app. It finds the two constants of macOS 27.3 at run time, because GitHub builds with Xcode 27.2. An earlier macOS has no such constants, and Vetro for Mac then asks nothing new.
- The permission has the states `allowed`, `someApps` and `notAllowed`. Only `notAllowed` makes a Session view-only, as before.
- The setup, the status line, Pair Device and the Permissions pane name the page and the choice (`AccessibilityGap`).
- The setup says before the click that a strong warning comes, and what Vetro does with the access. It does not call the warning normal.
- A new Mac gets the steps to add Vetro for Mac. Only some apps get the text to remove it and to add it again. Nobody proved yet that the switch for all apps works in the list.
- Only a button makes a request. For control, it asks and opens the list together. No check can open a question.
- Only Watch for Now goes on with no permission. The Session is then view-only, and the saved View-Only choice does not change.

## Unlock With iPhone

- A person cannot choose the Lock Screen as an app. So Vetro for Mac types the password only with a permission for all apps. It asks macOS before it gives the challenge and again directly before the keys (`canControlLockScreen`).
- With only some apps, the Mac types nothing. The phone gets the present answer `refusedAccessibilityDenied` and says to open Vetro on the Mac and to allow control of all apps.
- In Approvals, Unlock With iPhone says that it cannot work and names Permissions, which has the steps.
- This rule comes from the files of macOS 27.3. Nobody measured if macOS really drops the keys at the Lock Screen.

## What the phone says

- With only some apps, Vetro for Mac looks at the permission after each change of the front app. It does the same after a lost permission, when macOS permits an app again. When Vetro cannot control the front app, the phone gets the present reason `accessibilityMissing`. There is no new message.
- Vetro for Mac never stops this input itself. A tap can then bring a permitted app to the front.
- While the reason is active, Vetro for Mac looks again before each press. A pointer move, a scroll and a zoom ask macOS nothing.
- The reason and each refusal of one app give the same next step: open Vetro on the Mac and allow control of all apps.
- Menu search and Vetro Display stay open, because the reason is only about the front app (`blockOfTheWholeMac`). A drag on the phone also goes on (`blockOfThePointer`).

## Limits

- Nobody used Vetro for Mac with a permission for only some apps yet. A person must do this walk on macOS 27.3.
- A tap goes to the window below the pointer. For the Dock, Spotlight and Control Center, macOS never accepts a permission for one app. A tap there can do nothing while the front app is permitted, and the phone then gives no reason.
- macOS possibly changes a permission with no notice. With a permission for all apps, the Mac then shows the old state until a Vetro window opens or a person clicks Recheck.
- When a person removes and adds Vetro for Mac during a Session, View-Only stays on, as before. The phone then says to turn it off on the Mac.
- The texts name the English words of macOS. macOS shows these words in its own language.

## Formal model

- `formal/AccessibilityForApps.tla` has a change of the permission with and without a notice, a change of the front app, a press and a recheck.

## Acceptance criteria

- Given macOS 27.3 and no permission, then the setup opens the correct page and names the choice for all apps [criterion:ACCESS-SETUP-1].
- Given a permission for only some apps, then the Mac says so and names the steps that correct it [criterion:ACCESS-SOME-1].
- Given a front app that Vetro cannot control, then the phone gives the reason one time and one next step. The reason ends at the next press after the person corrects it [criterion:ACCESS-FRONT-1].
- Given a permission for all apps or an earlier macOS, then nothing changes and macOS shows no question [criterion:ACCESS-SAME-1].
- Given no permission, then the Session is view-only as before [criterion:ACCESS-NONE-1].
- Given a permission for only some apps, when the phone asks for an unlock, then the Mac types nothing and the phone names the step. Unlock With iPhone on the Mac also names it [criterion:ACCESS-UNLOCK-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| ACCESS-SETUP-1 | `access-per-app-check` | `Tests/InputEngineTests/AccessibilityPerAppTests.swift` |
| ACCESS-SETUP-1 | `host-pair-permission-ask` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |
| ACCESS-SETUP-1 | `host-setup-ask-order`, `host-setup-warning` | `apps/HostMacTests/HostSetupTests.swift` |
| ACCESS-SOME-1 | `access-some-apps-words` | `apps/HostMacTests/HostSomeAppsTests.swift` |
| ACCESS-FRONT-1 | `access-front-app-reason`, `access-next-press`, `access-none-to-some` | `apps/HostMacTests/HostSomeAppsTests.swift` |
| ACCESS-FRONT-1 | `client-front-app-block`, `client-app-refusal-words` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
| ACCESS-SAME-1 | `access-earlier-macos` | `Tests/InputEngineTests/AccessibilityPerAppTests.swift` |
| ACCESS-SAME-1 | `access-all-apps-unchanged` | `apps/HostMacTests/HostSomeAppsTests.swift` |
| ACCESS-NONE-1 | `access-some-to-none` | `apps/HostMacTests/HostSomeAppsTests.swift` |
| ACCESS-UNLOCK-1 | `access-unlock`, `access-unlock-page` | `apps/HostMacTests/HostSomeAppsTests.swift` |
