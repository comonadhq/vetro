# B20/S14 Mac App Homes Contract

This document gives the one place of each function in Vetro for Mac, and the rules for its texts (`#262`).

## Places

| Place | Functions |
|---|---|
| Remote Access | Sharing, View-Only, Stay Awake for Your Phone, Remote Address, Tailscale Account, Mac Name, Allow Other People, Cloudflare Tunnel, Quick Tunnel |
| Devices | Pair Device, Paired Devices |
| Ask | Ask Vetro, Ask for Approval, Microphone and Language, Shortcut, Apps That Ask Skips, Advanced |
| Approvals | Ask on Your Phone, Alert My Phone (only in a build with alerts), Unlock With iPhone, Commands of Claude Code |
| General | Updates, Update Channel, Start With the Mac, Black Screens in a Session, When a Session Ends, Open-Source Licenses |
| Permissions | Screen & System Audio Recording, Accessibility, Local Network, Microphone, App Management, Full Disk Access, Gesture Shortcuts |

- `HostFunction` holds the pane, the name, the sentence and the search words of each function (`apps/HostMac/UI/Settings/HostFunction.swift`).
- `Black Screens in a Session` shows only with its key (`docs/reference/b22-s4-black-screens-contract.md`). Without the key, the search does not find it.
- `home(_:)` marks the one row of a function. `HostFunctionTests` counts the marks in the sources and finds each start call in one file.
- The setup window shows the start with the Mac and Stay Awake one time. It is not a second home. After an update, a paired phone can connect before the setup. The setup then also shows the row of View-Only (`ViewOnlyRow`). The Settings window stays open for the person during the setup.

## Remote Access

- The pane has the Sharing card, then "Ways to This Mac" with one drawing and three rows: Wi-Fi, Tailscale and Cloudflare. Only Tailscale can have a blue button.
- Remote Address, Mac Name and Allow Other People need a Tailscale sign-in. They are below Tailscale Options after it. Before it, a search for one of them marks the Tailscale row.
- When other people can connect, Tailscale Options stays open.
- Set Up for Cloudflare opens a sheet with the sign-in, the tunnel token and Quick Tunnel. The fields for the protection are its second step.
- A tunnel with no Cloudflare Access keeps its warning on the pane.

Add a function in three steps:

1. Add its `HostFunction` to the array of its pane.
2. Put its row in the pane, with `home(_:)`.
3. Add its start call to `HostSources.startCalls` in the test.

## Search

- The field of the Settings window finds panes by title, and functions by name and by search words.
- A function shows its pane as the second line. A click opens the pane, scrolls to the row, marks it for one second and moves VoiceOver to it.
- A function with exactly the typed name comes first.
- `HostSettingsRoute` holds the pane, the row to show and the Pair Device sheet. A click on a pane shows no row.

## Ask

- The pane has five rows and, below them, the row Advanced. While Ask is off, the rows stay in view and wait. Only the switch and Advanced work.
- The switch opens the page with the nine facts first. It turns Ask on only after Turn On (ADR 0022).
- The first row gives one next step: Set Up with no Accessibility, or Stop while a request of a phone is open.
- Microphone and Language and Apps That Ask Skips open a small page each. The Ask bar opens the same two pages.
- Advanced has six pages: Understanding, Voice, Highlight, Local Tools, Skills and History. They use the rows and cards of the other panes.
- Each setting has one row. The key and Pause and Type are one row, the speech engine has one picker, and the model and its update share one row.
- Six old settings have a fixed value, and Vetro does not read an old choice of them:

| Old setting | Fixed value |
|---|---|
| Suggestion Threshold | The standard value of the model |
| Prepare the Model at Startup | When the Ask bar opens, on a Mac with 16 GB and free memory |
| Pause and Type | On, together with the shortcut |
| Line width | 3 points |
| Measure response time | Off. The code is gone |
| Test on This Mac | Gone. The download still runs its sample |

- The search finds Ask by each old name of a setting, also by the name of an old one.

## Approvals and Permissions

- Unlock and Passwords is the second card of Approvals, because the person says yes there from the phone. ADRs 0013, 0017 and 0023 hold its rules, and only its place changed.
- Fill Mac Password Prompts is always in view. It waits until Unlock With iPhone is on.
- Permissions holds only what macOS asks for, and the check of the gesture shortcuts. App Management and Full Disk Access stand below Optional.
- The status line in the sidebar gives its steps one time. On Permissions, it shows only its first line.

## Menu bar panel

- The panel shows if View-Only is on, and Change opens its row in Remote Access.
- The status line can start sharing from the panel, because it always gives the next step. The panel changes no other setting.
- A person turns on View-Only in three clicks. They are the menu bar icon, Change and the switch.
- A new device waits for its answer in the panel and in the Pair Device sheet. The answer is a task and not a setting.
- Pair Device opens over Devices from the panel, from the setup and from each next step.

## Texts

- Each switch has one sentence that says what happens when it is on. In the settings of Ask, `AskSwitchRow` and `AskCheckbox` do not compile without it.
- An error has two sentences. The first says what happened, and the second gives one next step.
- An error shows beside its control. A removal of a device that fails shows its error in Devices.
- No error shows a raw value. `HostErrorNotice` writes the cause to the system log, where macOS hides it as private.
- Vetro looks at the form of a Tunnel Token before it starts the tunnel. It finds the token also in the command that Cloudflare shows. It saves no token with a wrong form. A tunnel with a typed token that stops names the token.
- Each device in Devices has one plain line: Connected now, Ready with Tailscale, or the date of its pairing. The tooltip of its row has the name in Tailscale and the path. A Sign Out on the Mac deletes both.
- Remove asks first and says that the device must pair again.
- The texts call the network of the account Tailscale. They use no name of a protocol or of a part of the code.
- A value that the person copies from Cloudflare keeps the name that Cloudflare shows, such as Application Audience (AUD) Tag.

## Limits

- Vetro for Mac is in English only.
- A function that cannot work now keeps its row, and the row gives the next step. The three rows that need Tailscale are the exception. `remoteSetupNextStep` gives the step for the rows that need Tailscale. It agrees with the row of the Tailscale Account. The Mac has no list of reasons, because it has no Session of its own.
- The sign-in button says `Sign In to Tailscale` on both apps, as plain text with no logo (`docs/plans/first-day-journey.md` D16). The line "Vetro is not made by Tailscale." is near it.
- Ready with Tailscale says that Tailscale sees the device. It does not say that Vetro runs on it.
- The symbol of a device comes from its name, because a pairing saves no kind of device.
- No person who does not know Vetro used the new places yet.

## Acceptance criteria

- Given each function of the Mac app, then it has 1 place. A second place or a second start call fails a test [criterion:MACHOME-1].
- Given the name of a function, then the search finds it first and opens its pane at its row [criterion:MACHOME-2].
- Given the menu bar panel, then it starts sharing and changes 0 other settings, and the approval of a new device works there [criterion:MACHOME-3].
- Given each Pair Device link, then the sheet opens over Devices [criterion:MACHOME-4].
- Given each error, then it has 2 sentences and 0 raw values, and the window has 0 internal words. Each switch of Ask has its sentence. The sentence of the echo switch names the microphones that it works for [criterion:MACHOME-5].
- Given a row that cannot work now, then its 1 step helps in this state [criterion:MACHOME-6].
- Given the pane Ask, then it has 5 rows and Advanced, and each other setting of Ask has 1 place below Advanced [criterion:MACHOME-7].
- Given an old name of an Ask setting, then the search opens the row of its present place [criterion:MACHOME-8].
- Given a saved value of a deleted setting, then the fixed value holds [criterion:MACHOME-9].
- Given the setting Unlock With iPhone, then Approvals has its card, and Permissions has 0 rows about it [criterion:MACHOME-10].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MACHOME-1 | `host-function-one-home` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-2 | `host-function-search` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-3 | `host-menu-links` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-3 | `host-setup-view-only` | `apps/HostMacTests/HostSetupTests.swift` |
| MACHOME-3 | `host-function-shown-row` | `apps/HostMacTests/HostSetupAfterwardsTests.swift` |
| MACHOME-4 | `host-pair-route` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-5 | `host-problem-text`, `host-internal-names`, `host-switch-sentence` | `apps/HostMacTests/HostFunctionTests.swift` |
| MACHOME-5 | `host-tunnel-causes`, `host-tunnel-address`, `host-tunnel-token`, `host-tunnel-command`, `host-tunnel-stop` | `apps/HostMacTests/HostErrorPlacementTests.swift` |
| MACHOME-6 | `host-remote-next-step`, `host-signed-in-rows`, `host-device-names`, `host-device-line`, `host-device-symbol` | `apps/HostMacTests/HostRemoteSetupTests.swift` |
| MACHOME-5 | `host-removal-error` | `apps/HostMacTests/HostPeerRemovalTests.swift` |
| MACHOME-5 | `ask-echo-line` | `apps/HostMacTests/AskPaneTests.swift` |
| MACHOME-7 | `ask-pane-rows`, `ask-pane-next-step`, `ask-pane-skipped-line`, `ask-shortcut-line`, `ask-skipped-scroll`, `ask-advanced-pages` | `apps/HostMacTests/AskPaneTests.swift` |
| MACHOME-8 | `ask-search-old-names` | `apps/HostMacTests/AskPaneTests.swift` |
| MACHOME-9 | `ask-settings-fixed`, `ask-settings-unread`, `ask-model-room`, `ask-model-warm-up` | `apps/HostMacTests/AskPaneTests.swift` |
| MACHOME-10 | `permissions-optional`, `unlock-second-card`, `status-steps-once` | `apps/HostMacTests/HostPermissionsPaneTests.swift` |

`formal/MacAppPlaces.tla` holds the pane, the mark, the rows and the sheet.
