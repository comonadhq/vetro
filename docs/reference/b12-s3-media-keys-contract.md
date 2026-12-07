# B12/S3 Media, Brightness, and Volume Keys Contract

This document gives the facts of the B12/S3 code, each with its file.
It maps the criteria of B12/S3 to automated controls.
The plan in `docs/plans/vetro-v1/B12.md` and ADR 0011 record the decisions of this change.

## Wire protocol version 6

- `SystemAction` adds 8 hardware keys at raw values 9 to 16 (`Sources/CoreProtocol/InputEvent.swift`).
- Raw values are `brightnessDown = 9`, `brightnessUp = 10`, `mediaPrevious = 11`, `mediaPlayPause = 12`, `mediaNext = 13`, `volumeMute = 14`, `volumeDown = 15`, and `volumeUp = 16`.
- `InputEvent.decode` accepts raw values 1 to 16 and rejects 0 and 17 with `ProtocolError.valueOutOfRange`.
- `ControlMessage.currentProtocolVersion` is 6 (`Sources/CoreProtocol/ControlMessage.swift`).
- Live QUIC and Dual-WSS connections check `currentProtocolVersion` in the Noise readiness tag, before `hello` or `welcome`.
- Host `hello` and Client `welcome` keep the exact match rule, so a version 5 peer fails with `ProtocolError.unsupportedProtocolVersion(5)`.
- ADR 0011 records protocol version 6 and `SystemAction` raw values 9 to 16 (`docs/adr/0011-protocol-versions-for-v1-features.md`).

## Host system-defined media key injection

- `SystemMediaKeyTable.mediaKeyType(for:)` maps `SystemAction` raw values 9 to 16 to macOS `NX_KEYTYPE_*` values (`3, 2, 18, 16, 17, 7, 1, 0`) and returns `nil` for raw values 1 to 8 (`Sources/InputEngine/SystemMediaKeyTable.swift`).
- `HeldInputTracker` translates each media, brightness, or volume `SystemAction` into a key-down and key-up pair of `InjectedHIDAction.systemDefinedKey(keyType:isDown:)` (`Sources/InputEngine/HeldInputTracker.swift`).
- `CGEventInjector.makeSystemDefinedKeyEvent` builds a public AppKit `NSEvent` system-defined event with subtype 8, state `0x0A` or `0x0B`, and `data2 = -1`. It reads `cgEvent` with 0 private SPI (`Sources/InputEngine/EventInjector+SystemDefinedKey.swift`).
- `InputEngine` validates every media, brightness, and volume `SystemAction` through `validateInputGate` and uniform Focus Window frontmost checks (`Sources/InputEngine/InputEngine.swift`, `Sources/InputEngine/InputEngine+SurfaceSafety.swift`).
- View-only, forced view-only, untrusted Accessibility, pre-handshake, and non-frontmost Focus Window states inject 0 events.

## Client keyboard media controls row

- `MacKeyboardView.FunctionRow` cycles `.systemActions`, `.mediaControls`, and `.functionKeys` (`apps/ClientApple/UI/Deck/MacKeyboardLayout.swift`).
- `.systemActions` keeps `fn`, `Esc`, and the 5 baseline system actions (`spotlight`, `missionControl`, `spaceLeft`, `spaceRight`, `appSwitcher`).
- `.mediaControls` shows `fn`, `Esc`, and all 8 brightness, media, and volume keys in Mac top-row order.
- `MacKeyboardView` highlights `fn` when `functionRow` is not `.systemActions`, announces the active row title for VoiceOver, and forwards taps through `WorkspaceStore.triggerSystemAction` (`apps/ClientApple/UI/MacKeyboardView.swift`).
- `ClientScreen.workspaceMediaKeys` (`workspace-media-keys`) exports light and dark PNGs on iPhone and iPad alongside the 43 other screens (`apps/ClientApple/ScreenFixtures/ClientScreen.swift`, `apps/ClientApple/ScreenFixtures/Workspace.swift`).

## Client manual full-screen deck toggle

- `DeckAction.hideDeck` sits in the trailing deck bar cluster on iPhone and iPad and moves into More before `displayFocus` on narrow widths (`apps/ClientApple/UI/Deck/DeckBar.swift`, `apps/ClientApple/UI/Deck/DeckStyle.swift`).
- `DeckActionRunner` labels `.hideDeck` as "Hide Keyboard" with `keyboard.chevron.compact.down` in keyboard mode, and "Hide Trackpad" with `arrow.up.left.and.arrow.down.right` in trackpad mode (`apps/ClientApple/UI/Deck/DeckBarView.swift`).
- `FoldGeometrySnapshot.prefersFullScreen` resolves `.fullScreen` across iPhone, iPad, and foldable poses so `VideoDisplaySurfaceView` and `IndirectPointerCaptureView` fill the safe area for direct touch (`apps/ClientApple/Layout/FoldGeometryAdapter.swift`).
- `WorkspaceDeckVisibility` tracks `.automatic`, `.hidden`, and `.shown` states, resets to `.automatic` on disconnect, and keeps a one-tap `workspace.showDeckButton` ("Show Keyboard" or "Show Trackpad") in the top overlay bar (`apps/ClientApple/UI/WorkspaceRootView.swift`, `apps/ClientApple/UI/WorkspaceRootView+Workspace.swift`).
- `ClientScreen.workspaceFullScreen` (`workspace-fullscreen`) exports light and dark PNGs on iPhone and iPad for the manual full-screen workspace.

## Acceptance criteria

- All 16 `SystemAction` values round-trip at protocol version 6. Raw values 0 and 17 fail with `valueOutOfRange`, and version 5 fails hello and welcome with `unsupportedProtocolVersion(5)` [criterion:WIRE-MEDIA-1].
- `SystemMediaKeyTable` maps raw values 9 to 16 to `NX_KEYTYPE_*` values (`3, 2, 18, 16, 17, 7, 1, 0`). `CGEventInjector.makeSystemDefinedKeyEvent` encodes subtype 8 with `0x0A` down and `0x0B` up without live posting. Blocked Host gates inject 0 events [criterion:MEDIA-HOST-1].
- `MacKeyboardView.FunctionRow` cycles `.systemActions`, `.mediaControls`, and `.functionKeys` across all 3 width classes with 0 duplicate keys. All 8 media, brightness, and volume keys fit 320 pt width and forward over active Sessions [criterion:KEYS-MEDIA-1].
- Hiding the deck resolves `.fullScreen` on iPhone, iPad, and foldable poses with direct touch active. The top overlay bar keeps the one-tap restore button inside the window [criterion:FULLSCREEN-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WIRE-MEDIA-1 | `wire-media-system-actions-v6` | `Tests/CoreProtocolTests/MessageCodecLawTests.swift` | "All 16 SystemAction values round-trip at v6 and 0 or 17 fail" |
| WIRE-MEDIA-1 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |
| MEDIA-HOST-1 | `host-media-key-injection` | `Tests/InputEngineTests/SystemMediaKeyTests.swift` | "Media, brightness, and volume map to NX_KEYTYPE down/up" |
| KEYS-MEDIA-1 | `keyboard-media-row-layout` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` | "Function row cycles system actions, media controls, and F1 to F12" |
| FULLSCREEN-1 | `workspace-manual-fullscreen` | `apps/ClientAppleTests/FoldablePoseLayoutTests+HardwareInput.swift` | "Mounted iPhone manual full-screen keeps direct touch and controls" |

## Formal model

- `formal/HostInputSafety.tla` models the Host input gate across active Session state, view-only, forced view-only, and Accessibility trust.
- `NoInjectionWhenBlocked` holds: no system key or media key injects when the Session is inactive, view-only, forced view-only, or untrusted.
- `NoStuckInputsWhenInactiveOrViewOnly` and `ForcedViewOnlyDisablesInput` hold across disconnect, revocation, stop hosting, and Accessibility loss.
- The model has no `NX_KEYTYPE_*` numbers or SwiftUI keyboard geometry. `SystemMediaKeyTests`, `MessageCodecLawTests`, and `MacKeyboardLayoutTests` cover them.
