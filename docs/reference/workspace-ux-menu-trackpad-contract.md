# Workspace Menu Stability, Three-Zone Layout, and Full-Screen Trackpad Contract

This document gives the facts of the Client workspace menu, layout, and full-screen trackpad code, each with its file.
It maps the criteria for issues `#117`, `#118`, and `#115` to automated controls.
`CONTEXT.md`, `docs/plans/vetro-v1/B12.md`, ADR 0003, and ADR 0011 record the decisions of this change.

## Menu observation stability

- `WorkspaceStore.receiveTailnetState(_:)` updates `tailnetNodeState` through `setTailnetNodeStateIfChanged(_:)` only when the state changes (`apps/ClientApple/State/WorkspaceStore+Tailnet.swift`).
- `WorkspaceStore.receiveTailnetState(_:)` still refreshes `tailnetStatus` on each 2-second poll so `TailnetPageView` shows current peer path status.
- `WorkspaceStore.sessionStateMachine` uses `@ObservationIgnored` so frame and protocol traffic does not invalidate SwiftUI menus in the workspace (`apps/ClientApple/State/WorkspaceStore.swift`).
- `ClientProductivityState` uses `@MainActor @Observable final class` with per-property observation and `@ObservationIgnored` internal state (`apps/ClientApple/State/WorkspaceStore+Audio.swift`).
- `ClientProductivityState` provides discrete `fileTransferMenuMode` (`ClientFileTransferMenuMode`) and `isDictationActive` values that change only on discrete state transitions.
- `DeckMoreMenuButton` reads a discrete `DeckMoreMenuSnapshot` so live `frontmostAppBundleID`, `hostAudioState`, `latestResourceSnapshot`, byte counts, and volatile dictation text skip open menu refreshes (`apps/ClientApple/UI/Deck/DeckMoreMenuButton.swift`).
- `WorkspaceStatusBannersOverlay` and `WorkspaceVideoRegionView` isolate status banners and `cursorState` updates from `WorkspaceRootView` and `WorkspaceDeckView` (`apps/ClientApple/UI/WorkspaceRootView+Workspace.swift`).

## Three-zone workspace layout

- `WorkspaceTopStripView` places `WorkspaceDisconnectButton` on the left, `WorkspaceStatusPill` in the center, and `WorkspaceMacMenuButton` on the right (`apps/ClientApple/UI/Deck/WorkspaceTopStripView.swift`).
- `WorkspaceTopStripActions.disconnectImmediately(store:)` disconnects the active Session on one tap without a confirmation dialog.
- `WorkspaceStatusPill` opens `Connection Check` on tap when an active Host exists and keeps `Read-Only` as a sibling button for upgrade options (`apps/ClientApple/UI/Deck/WorkspaceStatusPill.swift`).
- `WorkspaceStatusPill` uses `ViewThatFits` so the top strip fits from `153 pt` fold panes up to iPad widths cleanly.
- `WorkspaceMacMenuItem.items(canControlHostPower:canControlHostCare:)` exposes `Mac Resources`, optional `Lock Mac` and `Sleep Mac...`, and optional `Clear Caches...` and `Remove App...` (`apps/ClientApple/UI/Deck/DeckBar.swift`).
- `deckBarItems(for:)` places `.inputSwitch` and `.zoom` in `leading`, `.dictation` in `center`, and `.displayFocus`, `.hideDeck`, and `.more` in `trailing` (`apps/ClientApple/UI/Deck/DeckBar.swift`).
- `DeckBar.overflowOrder` moves `.dictation` into `More` before `.hideDeck` on narrow panes such as `308 pt`, `178 pt`, and `153 pt`.
- `WorkspaceMoreMenuLayout.build(for:)` keeps Split `More` at 6 top-level rows on standard iPhone widths with `Input & Diagnostics` as a nested submenu (`apps/ClientApple/UI/Deck/DeckBar.swift`).
- The full-screen bar places `Disconnect` on the left and `WorkspaceStatusPill` in the center (`apps/ClientApple/UI/WorkspaceRootView+Workspace.swift`).
- On the right, the full-screen bar places the Trackpad mode button, `Show Keyboard` or `Show Trackpad`, and the compact `More` menu.

## Full-screen trackpad mode

- `ClientTouchAndToolbarState.isFullScreenTrackpadMode` defaults to `false` (`apps/ClientApple/State/WorkspaceStore+Gestures.swift`).
- `WorkspaceStore.setFullScreenTrackpadMode(_:)` cancels active scroll momentum, `pictureTouchEngine`, and `trackpadEngine` when the flag changes (`apps/ClientApple/State/WorkspaceStore+Gestures.swift`).
- `WorkspaceStore.clearConnectedSessionMetadata()` resets `isFullScreenTrackpadMode` to `false` when a Session disconnects or drops (`apps/ClientApple/State/WorkspaceStore+Session.swift`).
- `WorkspaceFullScreenTrackpadButton` toggles Trackpad mode in full screen with active tint, VoiceOver text, and identifier `workspace.fullScreenTrackpadButton` (`apps/ClientApple/UI/Deck/WorkspaceTopStripView.swift`).
- `IndirectPointerCaptureUIView` sends finger touches to `DirectPictureTouchEngine` when `isRelativeTrackpadModeActive` is `false` (`apps/ClientApple/UI/IndirectPointerCaptureView.swift`).
- When `isRelativeTrackpadModeActive` is `true`, `IndirectPointerCaptureUIView` sends finger touches to `TrackpadGestureEngine` (`apps/ClientApple/UI/IndirectPointerCaptureView+TrackpadMode.swift`).
- `TrackpadGestureEngine` handles relative movement, tap click, two-finger right-click, hold-and-drag, two-finger scroll with momentum, and multi-finger swipes.
- A change to `isRelativeTrackpadModeActive` cancels active drags and scrolls with zero stuck buttons or scroll phases.
- View-only and forced view-only Sessions send zero pointer, drag, scroll, or swipe events in full-screen Trackpad mode.
- Physical indirect pointer input (`touch.type == .indirectPointer`), local pinch zoom, and split-mode input stay intact.

## Acceptance criteria

- Repeated identical 2-second Tailnet polls and live productivity updates cause zero `DeckMoreMenuButton` refreshes. Peer status still updates, and discrete menu toggles still refresh the menu [criterion:WS-MENU-1].
- The top strip holds instant `Disconnect`, tappable `WorkspaceStatusPill`, and `Mac`. The deck bar centers `Dictation` with clean narrow overflow, and Split `More` stays at 6 rows with zero duplicates [criterion:WS-LAYOUT-1].
- Full-screen Trackpad mode defaults to direct touch and routes relative trackpad gestures when enabled. Mode toggle cancels active drags and scrolls, view-only sends zero events, and indirect pointer, local pinch, and deck exit stay intact [criterion:WS-TRACKPAD-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WS-MENU-1 | `workspace-more-menu-stable-on-tailnet-poll` | `apps/ClientAppleTests/WorkspaceMenuStabilityTests.swift` | "Identical Tailnet polls keep More stable" |
| WS-MENU-1 | `workspace-more-menu-isolated-from-productivity` | `apps/ClientAppleTests/WorkspaceMenuStabilityTests.swift` | "Unrelated productivity updates skip More" |
| WS-LAYOUT-1 | `workspace-three-zone-deck-bar` | `apps/ClientAppleTests/WorkspaceThreeZoneLayoutTests.swift` | "Deck bar centers Dictation and overflows narrowly" |
| WS-LAYOUT-1 | `workspace-top-strip-and-mac-menu` | `apps/ClientAppleTests/WorkspaceThreeZoneLayoutTests.swift` | "Top strip fits widths, disconnects, gates Mac menu" |
| WS-LAYOUT-1 | `workspace-compact-more-menu` | `apps/ClientAppleTests/WorkspaceThreeZoneLayoutTests.swift` | "Split and full-screen More menus stay compact" |
| WS-LAYOUT-1 | `deck-keeps-core-actions` | `apps/ClientAppleTests/DeckBarTests.swift` | "Core actions stay on the bar at phone width" |
| WS-LAYOUT-1 | `deck-shows-each-action-once` | `apps/ClientAppleTests/DeckBarTests.swift` | "Every width shows each action once" |
| WS-TRACKPAD-1 | `fullscreen-trackpad-default-direct` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` | "Full-screen defaults to direct touch when Trackpad mode is off" |
| WS-TRACKPAD-1 | `fullscreen-trackpad-relative-move-click` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` | "Trackpad mode moves relatively and clicks at cursor" |
| WS-TRACKPAD-1 | `fullscreen-trackpad-gestures` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` | "Trackpad mode handles drag, right-click, scroll, and swipes" |
| WS-TRACKPAD-1 | `fullscreen-trackpad-mode-switch-cancel` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` | "Switching Trackpad mode cancels active drag and scroll" |
| WS-TRACKPAD-1 | `fullscreen-trackpad-view-only` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` | "View-only and forced view-only Sessions emit zero events" |
| WS-TRACKPAD-1 | `fullscreen-trackpad-indirect-and-exit` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` | "Indirect pointer, local pinch, and deck exit stay intact" |

## Formal model

- `formal/ClientWorkspaceSafety.tla` models focus of the workspace, active Session state, view-only transitions, held keys, and active drags.
- `NoForwardingWhilePausedOrDisconnected`, `NoHeldKeysWhenBlurredOrDisconnected`, and `NoStuckDragWhenBlurredOrDisconnected` hold across disconnect, blur, and view-only transitions.
- The TLA+ model omits observation graphs in SwiftUI, layout widths, and mode switches between gesture engines. The tests for menu stability, layout, and full-screen trackpad cover those details.
