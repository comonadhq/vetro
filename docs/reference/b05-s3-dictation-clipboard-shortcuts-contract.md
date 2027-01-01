# B05/S3 On-Device Dictation, Clipboard Sync, and Mac Shortcut Bar Contract

`docs/reference/b22-s1-photos-and-images-contract.md` adds images, the private marks and the messages for a copy that does not come.

This document gives the facts of the B05/S3 code, each with its file.
It maps the acceptance criteria of B05/S3 to automated controls and the TLA+ model.
The plan in `docs/plans/vetro-v1/B05.md` records the decisions of this change.

## Protocol v8 and pure policies

- `ControlMessage.currentProtocolVersion` increases from 7 to 8 (`Sources/CoreProtocol/ControlMessage.swift`).
- Tag 9 changes from `clipboardText` to `clipboardFromHost(generation:revision:text:)`, with zero second clipboard path (`Sources/CoreProtocol/ControlMessage+ClipboardShortcutCodec.swift`).
- Tags 22 to 25 add `setClipboardSync(enabled:generation:)`, `clipboardPush`, `clipboardPushResult`, and `frontmostApp` with sender-role checks (`Sources/CoreProtocol/ControlMessage+ClipboardShortcutCodec.swift`, `Sources/CoreProtocol/SessionStateMachine.swift`).
- `HostClipboardEchoGuard`, `ClipboardPushGate`, `ClientClipboardPolicy`, and `DictationChunker` keep clipboard and dictation rules pure (`Sources/CoreProtocol/ClipboardPolicy.swift`).
- `ShortcutPreset` maps `FrontmostAppBundleID` values to Terminal, Xcode, Browser, Finder, Editor, and universal Mac bindings (`Sources/CoreProtocol/ShortcutPresets.swift`).
- `HeldInputTracker` strips line breaks from `dictatedText`, and `CGEventInjector.utf16EventChunks` splits Core Graphics events on Unicode scalar boundaries (`Sources/InputEngine/HeldInputTracker.swift`, `Sources/InputEngine/EventInjector.swift`).

## Host clipboard sync and frontmost application observer

- `HostPasteboard` reads and writes `NSPasteboard.general` with `changeCount` tracking (`apps/HostMac/Productivity/HostPasteboard.swift`).
- `HostSessionController+Clipboard` polls `NSPasteboard` only when clipboard sync is on, a sync generation is active, and `clientActivity` is foreground (`apps/HostMac/State/HostSessionController+Clipboard.swift`).
- `HostClipboardEchoGuard` skips Host-written `changeCount` values and resets its baseline before serving a fresh post-unlock generation (`apps/HostMac/State/HostSessionController+Clipboard.swift`).
- `ClipboardPushGate` blocks Client pushes in View-Only mode and returns `.duplicate` on retried `requestID` values (`apps/HostMac/State/HostSessionController+Clipboard.swift`).
- `HostFrontmostAppObserver` observes `NSWorkspace.didActivateApplicationNotification` and reports only `bundleIdentifier`, never window titles (`apps/HostMac/Productivity/HostFrontmostAppObserver.swift`, `apps/HostMac/State/HostSessionController+FrontmostApp.swift`).

## Client on-device dictation, clipboard sync, and shortcut bar

- `ClientDictationPolicy` permits dictation only while connected, interactive, active, unlocked, and focused, and while the Mac takes input. `voice-phone-contract.md` has the rules for a locked Mac and a password field (`apps/ClientApple/Dictation/ClientDictationPolicy.swift`).
- `SpeechAnalyzerDictationBackend` uses `DictationTranscriber`, `SpeechAnalyzer`, and `AssetInventory` with zero cloud fallback and shares `ClientAudioSessionCoordinator` with Mac Audio playback (`apps/ClientApple/Dictation/OnDeviceDictationEngine.swift`, `apps/ClientApple/Audio/ClientAudioSessionCoordinator.swift`).
- `WorkspaceStore+Dictation` sends UTF-8-safe 4096-byte `dictatedText` chunks without Return, cancels in-flight startup before opening the microphone, and checks generation in the send queue (`apps/ClientApple/State/WorkspaceStore+Dictation.swift`, `apps/ClientApple/State/WorkspaceStore+Outbound.swift`).
- `WorkspaceStore+Clipboard` applies Host clipboard items only for the active generation and pushes only on tap. It drops locked and stale items with zero queue (`apps/ClientApple/State/WorkspaceStore+Clipboard.swift`, `apps/ClientApple/Clipboard/ClientPasteboard.swift`).
- After Paste to Mac, the message "Ready on the Mac." has the button Paste. Only this tap presses Command-V, one time, and a block of the Mac stops it with its reason. The app calls clipboard sync Copy From Mac.
- `ShortcutBarView` switches per-app bindings from `.frontmostApp` and sends key combos through `PhysicalKeyboardForwarder` and the `SurfaceToken` gate (`apps/ClientApple/UI/Deck/ShortcutBarView.swift`, `apps/ClientApple/State/WorkspaceStore+Shortcuts.swift`).
- `project.yml` and `apps/ClientApple/Info.plist` declare `NSMicrophoneUsageDescription` with zero `UIBackgroundModes: audio` entries.

## Acceptance criteria

- On dictation start, on-device `DictationTranscriber` (`SpeechAnalyzer` and `AssetInventory`) sends UTF-8-safe 4096-byte `dictatedText` chunks with no Return. View-Only, background, or permission loss cancels dictation with zero cloud fallback [criterion:PROD-DICT-1].
- When clipboard sync is on, the Host pushes `NSPasteboard` changes without echo loops and stops during Privacy Lock. The Client drops locked items with zero queue, pushes only on tap, and blocks writes in View-Only mode [criterion:PROD-CLIP-1].
- When the frontmost Mac app changes, the Host sends only `NSWorkspace.frontmostApplication` bundle ID. The Client switches presets across Terminal, Xcode, Safari/Chrome, Finder, VS Code/Cursor, and universal fallback through the `SurfaceToken` gate [criterion:PROD-SHORTCUT-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| PROD-DICT-1 | `wire-b05-s3-v8` | `Tests/CoreProtocolTests/ClipboardAndShortcutPolicyTests.swift` | "Protocol v8 round-trips tag 9 and tags 22 to 25" |
| PROD-DICT-1 | `dictation-chunker-utf8-no-return` | `Tests/CoreProtocolTests/ClipboardAndShortcutPolicyTests.swift` | "DictationChunker strips breaks into UTF-8 chunks" |
| PROD-DICT-1 | `client-dictation-chunks-and-cancel` | `apps/ClientAppleTests/ClientDictationClipboardShortcutTests.swift` | "Dictation chunks UTF-8 without Return and cancels" |
| PROD-CLIP-1 | `wire-b05-s3-v8` | `Tests/CoreProtocolTests/ClipboardAndShortcutPolicyTests.swift` | "Protocol v8 round-trips tag 9 and tags 22 to 25" |
| PROD-CLIP-1 | `clipboard-policy-echo-and-gate` | `Tests/CoreProtocolTests/ClipboardAndShortcutPolicyTests.swift` | "Echo guard and push gate enforce clipboard policy" |
| PROD-CLIP-1 | `host-clipboard-auto-sync-no-echo` | `apps/HostMacTests/HostClipboardAndShortcutTests.swift` | "Host auto-syncs NSPasteboard changes without echo loops" |
| PROD-CLIP-1 | `host-clipboard-viewonly-blocked` | `apps/HostMacTests/HostClipboardAndShortcutTests.swift` | "Host blocks Client clipboard push in View-Only mode" |
| PROD-CLIP-1 | `host-clipboard-privacy-lock-stop` | `apps/HostMacTests/HostClipboardAndShortcutTests.swift` | "Host suppresses clipboard sync during Privacy Lock" |
| PROD-CLIP-1 | `client-clipboard-explicit-push-and-viewonly` | `apps/ClientAppleTests/ClientDictationClipboardShortcutTests.swift` | "Clipboard syncs, pushes on tap, blocks View-Only" |
| PROD-CLIP-1 | `client-clipboard-privacy-lock-drops` | `apps/ClientAppleTests/ClientDictationClipboardShortcutTests.swift` | "Privacy Lock drops Host clipboard updates with zero queued items" |
| PROD-CLIP-1 | `client-clipboard-paste-button` | `apps/ClientAppleTests/ClientClipboardPasteTests.swift` | "Paste presses Command-V one time, also after two taps" |
| PROD-CLIP-1 | `client-clipboard-paste-blocked` | `apps/ClientAppleTests/ClientClipboardPasteTests.swift` | "A block after the copy sends no key and says why" |
| PROD-CLIP-1 | `client-clipboard-no-auto-paste` | `apps/ClientAppleTests/ClientClipboardPasteTests.swift` | "A copy on the Mac pastes nothing by itself" |
| PROD-SHORTCUT-1 | `wire-b05-s3-v8` | `Tests/CoreProtocolTests/ClipboardAndShortcutPolicyTests.swift` | "Protocol v8 round-trips tag 9 and tags 22 to 25" |
| PROD-SHORTCUT-1 | `shortcut-presets-bundle-mapping` | `Tests/CoreProtocolTests/ClipboardAndShortcutPolicyTests.swift` | "ShortcutPreset maps apps and fallback presets" |
| PROD-SHORTCUT-1 | `host-frontmost-app-bundle-id-only` | `apps/HostMacTests/HostClipboardAndShortcutTests.swift` | "Host sends only frontmost bundle ID and gates shortcut keys" |
| PROD-SHORTCUT-1 | `client-shortcut-presets-and-surface-gate` | `apps/ClientAppleTests/ClientDictationClipboardShortcutTests.swift` | "Shortcut presets switch and gate keys" |

These tests also guard the criteria, with no marker:

- `PROD-DICT-1`: "View-Only cancellation during asset preparation never opens microphone", "Queued dictation chunk does not send after View-Only cancellation ends", and "Audio session coordinator keeps playback and recording coordinated" in `apps/ClientAppleTests/ClientDictationClipboardShortcutTests.swift`.
- `PROD-DICT-1`: "CGEvent unicode chunking never splits UTF-16 surrogate pairs at the 20-unit limit" in `Tests/InputEngineTests/InputEngineTests.swift`.
- `PROD-CLIP-1`: "Delayed pre-lock Host clipboard frame delivered after unlock is dropped" in `apps/ClientAppleTests/ClientDictationClipboardShortcutTests.swift`.
- `PROD-CLIP-1` and `PROD-DICT-1`: "Suspended welcome never activates a clipboard generation after Privacy Lock starts", "Audio flush never reorders a background control after a later foreground resume", and "Delayed release of a cancelled dictation lease keeps the replacement microphone active" in `apps/ClientAppleTests/ClientProductivityConcurrencyTests.swift`.
- `PROD-CLIP-1` and `PROD-SHORTCUT-1`: "Foreground lease renewal keeps unpolled clipboard changes and Privacy Lock stops app observer" in `apps/HostMacTests/HostClipboardAndShortcutTests.swift`.

## Formal model

- `formal/ProductivitySessionSafety.tla` and `formal/ProductivitySessionSafety.cfg` model dictation authorization, echo guards, and Privacy Lock generation drops. They also model View-Only push checks, bundle-ID updates, and `SurfaceToken` gates.
- Swift unit and integration controls test UTF-8 4096-byte chunking, surrogate-pair boundaries, and no-Return stripping outside the model.
- Six domain safety invariants and `TypeOK` pass TLC with one worker across 413,508 distinct states.
- Each negative control fails TLC on its target invariant:

| Invariant | Injected defect | Observed TLC failure |
|---|---|---|
| `NoDictationWhenBlocked` | Leave `dictationState` unchanged in `ToggleViewOnly` | `Error: Invariant NoDictationWhenBlocked is violated.` |
| `NoDictationWhenBlocked` | Leave `dictationState` unchanged in `ToggleInputBlock` | `Error: Invariant NoDictationWhenBlocked is violated.` |
| `NoClipboardEchoLoop` | Remove `hostChangeCount # hostLastWrittenCount` in `HostPollClipboard` | `Error: Invariant NoClipboardEchoLoop is violated.` |
| `NoViewOnlyOrDuplicateClipboardPush` | Replace `IF viewOnly` with `IF FALSE` in `ClientPushClipboard` | `Error: Invariant NoViewOnlyOrDuplicateClipboardPush is violated.` |
| `NoClipboardLeakUnderPrivacyLock` | Leave `hostBaselineCount` unchanged in `HostAckClipboardGeneration` | `Error: Invariant NoClipboardLeakUnderPrivacyLock is violated.` |
| `NoClipboardLeakUnderPrivacyLock` | Remove `inFlightClipGen = clientActiveClipGen` in `DeliverClipboardToClient` | `Error: Invariant NoClipboardLeakUnderPrivacyLock is violated.` |
| `NoWindowTitleInFrontmostApp` | Set `sentWindowTitle' = TRUE` in `FrontmostAppChanged` | `Error: Invariant NoWindowTitleInFrontmostApp is violated.` |
| `NoForbiddenShortcutInjection` | Remove `rev = hostSurfaceRev` from `TriggerShortcut` | `Error: Invariant NoForbiddenShortcutInjection is violated.` |
