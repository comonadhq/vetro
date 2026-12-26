# B20/S14 Mac App Homes Contract

This document gives the one place of each function in Vetro for Mac, and the rules for its texts (`#262`).

## Places

| Place | Functions |
|---|---|
| Remote Access | Sharing, View-Only, Remote Address, Tailscale Account, Mac Name, Allow Other People, Cloudflare Tunnel, Quick Tunnel |
| Devices | Pair Device, Paired Devices |
| Approvals | Ask on Your Phone, Alert My Phone (only in a build with alerts), Find a Step on the Screen, Commands of Claude Code |
| General | Updates, Update Channel, Start With the Mac, Black Screens in a Session, When a Session Ends, Open-Source Licenses |
| Permissions | Screen Recording, Accessibility, App Management, Full Disk Access, Unlock With iPhone, Gesture Shortcuts |

- `HostFunction` holds the pane, the name, the sentence and the search words of each function (`apps/HostMac/UI/Settings/HostFunction.swift`).
- `Black Screens in a Session` shows only with its key (`docs/reference/b22-s4-black-screens-contract.md`). Without the key, the search does not find it.
- `home(_:)` marks the one row of a function. `HostFunctionTests` counts the marks in the sources and finds each start call in one file.
- The first setup shows Start With the Mac and Share by Itself one time, before the window has panes. It is not a second home. After an update, a paired phone can connect before the setup. The setup then also shows the row of View-Only (`ViewOnlyRow`).

Add a function in three steps:

1. Add its `HostFunction` to the array of its pane.
2. Put its row in the pane, with `home(_:)`.
3. Add its start call to `HostSources.startCalls` in the test.

## Search

- The field of the Settings window finds panes by title, and functions by name and by search words.
- A function shows its pane as the second line. A click opens the pane, scrolls to the row, marks it for one second and moves VoiceOver to it.
- `HostSettingsRoute` holds the pane, the row to show and the Pair Device sheet. A click on a pane shows no row.

## Menu bar panel

- The panel shows if View-Only is on, and Change opens its row in Remote Access.
- The status line can start sharing from the panel, because it always gives the next step. The panel changes no other setting.
- A person turns on View-Only in three clicks. They are the menu bar icon, Change and the switch.
- A new device waits for its answer in the panel and in the Pair Device sheet. The answer is a task and not a setting.
- Pair Device opens over Devices from the panel, from the setup and from each next step.

## Texts

- Each switch has one sentence that says what happens when it is on.
- An error has two sentences. The first says what happened, and the second gives one next step.
- An error shows beside its control. A removal of a device that fails shows its error in Devices.
- No error shows a raw value. `HostErrorNotice` writes the cause to the system log, where macOS hides it as private.
- Vetro looks at the form of a Tunnel Token before it starts the tunnel. It finds the token also in the command that Cloudflare shows. It saves no token with a wrong form. A tunnel with a typed token that stops names the token.
- Devices shows the name of a device in Tailscale. With no name, it says only that, because a Sign Out on the Mac also deletes the names.
- The texts call the network of the account Tailscale. They use no name of a protocol or of a part of the code.
- A value that the person copies from Cloudflare keeps the name that Cloudflare shows, such as Application Audience (AUD) Tag.

## Limits

- Vetro for Mac is in English only.
- A function that cannot work now keeps its row, and the row gives the next step. `remoteSetupNextStep` gives the step for the rows that need Tailscale. It agrees with the row of the Tailscale Account. The Mac has no list of reasons, because it has no Session of its own.
- The sign-in button keeps the text "Sign in to your tailnet", because the owner chose it until Tailscale answers on brand text (`B10` D19).
- No person who does not know Vetro used the new places yet.

## Acceptance criteria

- Given each function of the Mac app, then it has 1 place. A second place or a second start call fails a test [criterion:MACHOME-1].
- Given the name of a function, then the search finds it first and opens its pane at its row [criterion:MACHOME-2].
- Given the menu bar panel, then it starts sharing and changes 0 other settings, and the approval of a new device works there [criterion:MACHOME-3].
- Given each Pair Device link, then the sheet opens over Devices [criterion:MACHOME-4].
- Given each error, then it has 2 sentences and 0 raw values, and the window has 0 internal words [criterion:MACHOME-5].
- Given a row that cannot work now, then its 1 step helps in this state [criterion:MACHOME-6].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MACHOME-1 | `host-function-one-home` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-2 | `host-function-search` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-3 | `host-menu-links` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-3 | `host-setup-view-only`, `host-setup-shows-row` | `apps/HostMacTests/HostSetupViewTests.swift` |
| MACHOME-4 | `host-pair-route` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-5 | `host-problem-text`, `host-internal-names` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-5 | `host-tunnel-causes`, `host-tunnel-address`, `host-tunnel-token`, `host-tunnel-command`, `host-tunnel-stop` | `apps/HostMacTests/HostErrorPlacementTests.swift` |
| MACHOME-6 | `host-remote-next-step`, `host-signed-in-rows`, `host-device-names` | `apps/HostMacTests/HostRemoteSetupTests.swift` |
| MACHOME-5 | `host-removal-error` | `apps/HostMacTests/HostPeerRemovalTests.swift` |

`formal/MacAppPlaces.tla` holds the pane, the mark, the rows and the sheet.
