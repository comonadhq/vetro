# B20/S1 Two Screen Models, Full and Split Views

This contract gives the facts of the Session screen of the Client, each with its file.
It replaces the menu, three-zone and trackpad contract of issues `#115`, `#117` and `#118`.
`docs/plans/vetro-v1/B20.md` holds the decisions.

## State

- `ScreenSetup` holds the model, the view and the keyboard (`apps/ClientApple/State/ScreenModel.swift`). It replaces the input mode, the deck visibility and the full-screen Trackpad mode.
- `ScreenSetup.routing(on:)` is the only gesture table. On the picture, Touch touches the Mac and Pointer moves the pointer. The trackpad always moves the pointer.
- `ScreenSetup.selecting(_:)` changes one thing for each tool. Windows and This Mac change nothing.
- `WorkspaceStore.applyScreenSetup(_:)` cancels scroll momentum, drags and touches when the model or the view changes (`apps/ClientApple/State/WorkspaceStore+Screen.swift`).
- `ScreenSetupPreference` stores the setup for each paired Mac. With no stored setup, an iPad starts in Full with Touch, and an iPhone starts in Split with Pointer.
- On an iPad, a hardware keyboard or pointer opens Full. The old setup returns when the person removes it, unless they selected a tool in that time.

## Layout

- `FoldGeometryAdapter.computeLayout(for:)` gives each region in screen points, with no padding and no gap (`apps/ClientApple/Layout/FoldGeometryAdapter.swift`).
- Full gives the picture the whole screen, also behind the status bar and the home indicator. The keyboard floats.
- Split on an iPhone gives the picture its natural height at full width. The keyboard and the trackpad share the rest.
- Split on an iPad in landscape starts with 60 percent for the picture. A divider moves it from 45 to 75 percent, and Swap Sides changes the trackpad side.
- An iPhone in landscape is always Full, because a split picture is too small there.
- A half-open fold puts the picture above the crease and the controls below it. An open fold with a vertical crease puts them side by side.
- The Client reports the size of the picture region, not of the screen, for the shape of the Vetro Display.

## Controls

- `ToolFanView` shows one button. In Split it stays on the trackpad. In Full it floats at the lower right corner, and it fades after 3 seconds (`apps/ClientApple/UI/Deck/ToolFanView.swift`).
- The fan shows Pointer, Touch, Split View, Keyboard, Windows and This Mac, each with a name and a symbol. A white edge marks each active tool.
- With VoiceOver or an accessibility text size, a list replaces the fan.
- An open fan is modal. Assistive tools cannot reach the picture, the keyboard or the trackpad behind it, and a closed fan has no hidden tools.
- `MacPanelView` holds sound, clipboard, files, zoom, resources, power, care, help and End Session (`apps/ClientApple/UI/Deck/MacPanelView.swift`). It replaces the top strip, the deck bar and both More menus.
- The panel opens as high as its content, so End Session is visible without a scroll at the default text size.
- End Session needs 2 taps, because the panel opens first.

## Blocked input

- `HostSessionController.currentInputBlock` is the only place that decides why the Host refuses input (`apps/HostMac/State/HostSessionController+InputBlock.swift`). A locked screen comes first, then the permissions, View-Only and an open password field.
- The Host sends `ControlMessage.inputBlock` only when the reason changes. An input event starts the check for a password field, so the Host needs no timer.
- macOS refuses all remote input while a password field is open, also the pointer. The Host keeps that rule and never types there.
- The Client shows the state and 1 next step in a banner for 6 seconds (`apps/ClientApple/UI/InputBlockBannerView.swift`). A new touch or key press shows it again.
- The button keeps an orange mark while the block lasts, and VoiceOver reads the state as its value.
- A Host without feature bit 13 gives no reason. The Client then names View-Only or the locked screen from the older messages.

## Removed criteria

| Criterion | Reason |
|---|---|
| WS-MENU-1 | The More menu is gone. A sheet with tiles replaces it, and a poll cannot close it |
| WS-LAYOUT-1 | The top strip and the deck bar are gone. SM-LAYOUT-1 and SM-TOOL-1 replace it |
| WS-TRACKPAD-1 | The Pointer model replaces the mode. SM-MODEL-1 holds its tests |
| DECK-1 | The deck bar is gone. SM-TOOL-1 replaces it |

## Acceptance criteria

- Given each model, surface and view, then one gesture has one result, and Pointer handles move, click, drag, right-click, scroll and swipes [criterion:SM-MODEL-1].
- Given a model or view change, then each held drag and scroll ends and 0 buttons stay pressed [criterion:SM-RELEASE-1].
- Given each Mac, then its last setup returns. A hardware keyboard on an iPad opens Full, and the old setup returns without it [criterion:SM-SETUP-1].
- Given 5 iPhone and 3 iPad sizes, then Full gives the picture the whole screen. Split shows picture, keyboard and trackpad with no empty band [criterion:SM-LAYOUT-1].
- Given each tool, then it changes one thing. The button stays on screen, clear of the menu bar, the keyboard and each banner [criterion:SM-TOOL-1].
- Given a locked, View-Only or refused Mac, or an open password field, then the Host sends 1 reason and injects 0 events. The Client names the state and 1 next step [criterion:SM-BLOCK-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| SM-MODEL-1 | `screen-model-gesture-table` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-MODEL-1 | `fullscreen-trackpad-default-direct`, `fullscreen-trackpad-relative-move-click`, `fullscreen-trackpad-gestures`, `fullscreen-trackpad-view-only`, `fullscreen-trackpad-indirect-and-exit` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` |
| SM-MODEL-1 | `fullscreen-pinch-yields-to-swipes` | `apps/ClientAppleTests/FullScreenTrackpadModeTests+Pinch.swift` |
| SM-RELEASE-1 | `screen-model-release` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-RELEASE-1 | `fullscreen-trackpad-mode-switch-cancel` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` |
| SM-SETUP-1 | `screen-setup-per-mac`, `screen-hardware-input` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-LAYOUT-1 | `split-phone-no-bands`, `full-edge-to-edge`, `split-ipad-share` | `apps/ClientAppleTests/FoldablePoseLayoutTests.swift` |
| SM-TOOL-1 | `screen-tool-changes-one-thing` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-TOOL-1 | `tool-button-place` | `apps/ClientAppleTests/FoldablePoseLayoutTests.swift` |
| SM-TOOL-1 | `banner-clear-of-controls`, `banner-clear-of-crease` | `apps/ClientAppleTests/WorkspaceBannerLayoutTests.swift` |
| SM-BLOCK-1 | `input-block-wire` | `Tests/CoreProtocolTests/InputBlockReasonTests.swift` |
| SM-BLOCK-1 | `host-input-block-reasons` | `apps/HostMacTests/HostInputBlockTests.swift` |
| SM-BLOCK-1 | `client-input-block-notice` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
