# B15/S3 Keyboard Toolbar Editor, Gesture Guide, and Host Shortcut Warning Contract

This document gives the facts of the B15/S3 code, each with its file.
It maps the acceptance criteria of B15/S3 to automated controls and the TLA+ model.
The plan in `docs/plans/vetro-v1/B15.md` records the decisions of this change.
This session changes 0 wire messages and keeps `ControlMessage.currentProtocolVersion` at 8.

## Host modifier propagation and gesture shortcut warning

- `SystemShortcutTable.gestureShortcutActions` lists the 5 shortcut-backed gesture actions: `.missionControl`, `.appExpose`, `.spaceLeft`, `.spaceRight`, and `.showDesktop` (`Sources/InputEngine/SystemShortcutTable.swift`).
- `HeldInputTracker` propagates `activeModifiers` into `.mouseMove`, `.mouseDragged`, and `.mouseButton` actions (`Sources/InputEngine/HeldInputTracker.swift`).
- `CGEventInjector.makeMouseEvent` applies active modifier flags to constructed mouse events (`Sources/InputEngine/EventInjector.swift`).
- `CGEventInjector.makeKeyEvent` emits `.flagsChanged` for macOS modifier scancodes `0x36` to `0x3E` and sets modifier flags on key events (`Sources/InputEngine/EventInjector.swift`).
- `HostGestureShortcutChecker` reads `com.apple.symbolichotkeys` and compares each entry against `InputEngine.SystemShortcutTable.gestureShortcutActions` (`apps/HostMac/Productivity/HostGestureShortcutChecker.swift`).
- `HostGestureShortcutChecker.decodeModifiers` ignores function and numeric-pad bits (`0x800000` and `0x200000`) and decodes `capsLock`, `shift`, `control`, `option`, and `command`.
- `HostGestureShortcutChecker.evaluate` reports `.allMatching`, `.warnings([HostGestureShortcutWarning])`, or `.failed(String)` when the domain is unavailable or invalid.
- `HostSessionController+GestureShortcuts` runs `recheckGestureShortcuts()` when a Session starts, when Settings opens, and when permissions recheck (`apps/HostMac/State/HostSessionController+GestureShortcuts.swift`, `apps/HostMac/State/HostSessionController+Session.swift`, `apps/HostMac/UI/Settings/HostSettingsView.swift`).
- `PermissionsPane` and `HostMenuBarView` show active shortcut warnings, failed check messages, a dismiss control, and a reopen control (`apps/HostMac/UI/Settings/PermissionsPane.swift`, `apps/HostMac/UI/HostMenuBarView.swift`).

## Client gesture catalog, first-run guide, and gesture list

- `TouchGestureCatalog` holds the single source of truth for pointer, scroll, three-finger swipe, four-finger swipe, and pinch gestures using `LocalizedStringResource` values with 0 `.xcstrings` files (`apps/ClientApple/Input/TouchGestureCatalog.swift`).
- `TrackpadGestureEngine` calls `TouchGestureCatalog.swipeAction(for:direction:)` so the gesture guide and the gesture engine share one mapping (`apps/ClientApple/Input/TrackpadGestureEngine+Transitions.swift`).
- `WorkspaceStore+Gestures` opens `.firstRunGuide` on the first connected Session and saves dismissal in `UserDefaults`. Dismissed guides stay hidden on later Sessions, and the deck and Settings open `.gestureList` (`apps/ClientApple/State/WorkspaceStore+Gestures.swift`, `apps/ClientApple/State/WorkspaceStore+Receive.swift`).
- `WorkspaceRootView` closes an open gesture sheet when Privacy Lock engages without marking the first-run guide dismissed (`apps/ClientApple/UI/WorkspaceRootView.swift`).
- `GestureGuideSheetView` shows all catalog entries grouped by category with a VoiceOver accessibility label on each row (`apps/ClientApple/UI/GestureGuideSheetView.swift`).

## Client toolbar editor and hold-key actions

- `KeyboardToolbarConfiguration` and `KeyboardToolbarCatalog` store per-device order for the system, media, F1 to F12, and modifier rows plus per-key `ToolbarHoldAction` values (`apps/ClientApple/Input/KeyboardToolbarConfiguration.swift`, `apps/ClientApple/Input/KeyboardToolbarCatalog.swift`).
- `KeyboardToolbarConfiguration.normalized()` is idempotent, removes unknown or duplicate key IDs, and restores missing canonical keys.
- `KeyTouchEngine` tracks hold thresholds at `0.28` seconds and emits `.hold` and `.release` across single or multi-key holds. It triggers system actions and shortcuts once per hold, and emits `.press` on short taps (`apps/ClientApple/Input/KeyTouchEngine.swift`).
- The function, system and media keys are on the `fn` layer. `esc`, `tab` and `shift` have a fixed place, and each one can have a hold action.
- `PhysicalKeyboardForwarder` emits real `InputEvent.key` down and up events for held on-screen modifiers. It preserves held modifiers across tapped keys and shortcuts, and clears them in `releaseAllHeldKeysWithoutPausing()` (`apps/ClientApple/Input/PhysicalKeyboardForwarder.swift`).
- `WorkspaceStore+Keyboard` gates hold actions on connected, focused, interactive, and ready `SurfaceToken` state and allows cleanup key-up dispatch (`apps/ClientApple/State/WorkspaceStore+Keyboard.swift`).
- `MacKeyboardView` renders customized key orders, runs hold gestures, and speaks both tap and hold actions for VoiceOver. It cancels holds on disappear, blur, view-only, surface reset, or config change (`apps/ClientApple/UI/MacKeyboardView.swift`, `apps/ClientApple/UI/Deck/MacKeyboardLayout.swift`).
- `ToolbarEditorSheetView` lets the user reorder rows, assign hold actions, and reset defaults from This Mac and Settings (`apps/ClientApple/UI/ToolbarEditorSheetView.swift`, `apps/ClientApple/UI/Deck/MacPanelView.swift`, `apps/ClientApple/UI/Settings/KeyboardTrackpadSettingsView.swift`).

## Acceptance criteria

- Reordered function or modifier row keys and changed hold actions persist per device. Held modifiers emit real key-down and key-up phases, held actions fire once, and short taps type tap actions. View-only emits 0 events, and VoiceOver speaks tap and hold actions [criterion:TOOLBAR-1].
- The first connected Session opens the gesture guide, and dismissal persists across later Sessions. The deck and Settings open the gesture list, and the catalog matches the Client engine [criterion:GUIDE-1].
- Off, remapped, or unreadable macOS gesture shortcuts produce Host warnings or failure notices on Settings open and Session start. Matching shortcuts produce 0 warnings, and dismissed warnings reopen from the Host UI [criterion:SHORTCUT-WARN-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| TOOLBAR-1 | `keyboard-toolbar-layout` | `apps/ClientAppleTests/KeyboardToolbarTests.swift` | "Toolbar configuration reorders rows, normalizes idempotently, and persists" |
| TOOLBAR-1 | `toolbar-hold-phases` | `apps/ClientAppleTests/KeyboardToolbarTests.swift` | "Held modifiers emit real key down/up, clear on view-only, and block in view-only" |
| GUIDE-1 | `gesture-catalog-matches-engine` | `apps/ClientAppleTests/TouchGestureGuideTests.swift` | "Gesture catalog matches what the Client engine sends" |
| GUIDE-1 | `gesture-guide-first-run-lifecycle` | `apps/ClientAppleTests/TouchGestureGuideTests.swift` | "First Session shows guide, persists dismissal, and deck opens list" |
| SHORTCUT-WARN-1 | `host-shortcut-warning-check` | `apps/HostMacTests/HostGestureShortcutTests.swift` | "Matching macOS gesture shortcuts produce zero warnings" |
| SHORTCUT-WARN-1 | `host-shortcut-warning-alerts` | `apps/HostMacTests/HostGestureShortcutTests.swift` | "Off and remapped shortcuts warn and name the gesture and combination" |
| SHORTCUT-WARN-1 | `host-shortcut-warning-reopen` | `apps/HostMacTests/HostGestureShortcutTests.swift` | "Opening Settings checks shortcuts and dismissed warnings reopen" |

These tests also guard the criteria, with no marker:

- `TOOLBAR-1`: "VoiceOver accessibility label speaks both the tap action and the hold action" and "Hardware keystrokes preserve held toolbar modifiers and combine with physical modifiers" in `apps/ClientAppleTests/KeyboardToolbarTests.swift`.
- `TOOLBAR-1`: "A modifier tap latches it, and a hold sends the real key down and up", "Two keys that hold one modifier release it when the last finger lifts", and "A key with its own hold action runs the action one time, and a tap types the key" in `apps/ClientAppleTests/KeyTouchEngineTests.swift`.
- `TOOLBAR-1`: "Held Command modifier attaches to clicks and clears on key-up or releaseAllInputs" and "Held modifier flags propagate to mouse CGEvents and modifier keys emit flagsChanged" in `Tests/InputEngineTests/InputEngineTests.swift`.
- `SHORTCUT-WARN-1`: "Unreadable or empty com.apple.symbolichotkeys reports a failed check" and "Starting a Session runs the shortcut check and shows read failures in the menu bar" in `apps/HostMacTests/HostGestureShortcutTests.swift`.
- `SHORTCUT-WARN-1`: "Gesture shortcut table exposes the five checked macOS shortcuts and readable labels" in `Tests/InputEngineTests/SystemShortcutTests.swift`.

## Formal model

- `formal/ToolbarHoldAndShortcutSafety.tla` and `formal/ToolbarHoldAndShortcutSafety.cfg` model toolbar hold-key lifecycles, concurrent dual-key modifier holds, first-run guide dismissal persistence, Privacy Lock sheet closing, and Host shortcut check warnings.
- Swift unit and integration controls cover idempotent row normalization, `UserDefaults` persistence, `CGEvent` construction, `com.apple.symbolichotkeys` plist parsing, and VoiceOver labels outside the model.
- Five domain safety invariants and `TypeOK` pass TLC with one worker across 32,208 distinct states.
- Each negative control fails TLC on its target invariant:

| Invariant | Injected defect | Observed TLC failure |
|---|---|---|
| `NoHoldEventWhenBlocked` | Replace `IF InputAllowed` with `IF TRUE` in `EvaluateHold` | `Error: Invariant NoHoldEventWhenBlocked is violated.` |
| `NoHoldEventWhenBlocked` | Replace `IF InputAllowed` with `IF InputAllowed \/ keyConfig[k] = "action"` in `EvaluateHold` | `Error: Invariant NoHoldEventWhenBlocked is violated.` |
| `NoStuckHeldModifier` | Set `hostHeldCmd' = FALSE` without checking other held keys in `TouchUp` | `Error: Invariant NoStuckHeldModifier is violated.` |
| `HeldActionFiresAtMostOnce` | Allow `touchPhase[k] \in {"down", "triggered"}` in `EvaluateHold` | `Error: Invariant HeldActionFiresAtMostOnce is violated.` |
| `DismissedGuideStaysHidden` | Remove `~guideDismissed` from `ConnectSession` | `Error: Invariant DismissedGuideStaysHidden is violated.` |
| `ShortcutWarningMatchesState` | Keep `warningDismissed` unchanged in `PerformHostShortcutCheck` | `Error: Invariant ShortcutWarningMatchesState is violated.` |
