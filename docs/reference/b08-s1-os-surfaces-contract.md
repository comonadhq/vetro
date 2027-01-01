# B08/S1 iOS Widgets, Control Center, and Siri Session Launch Contract

This document records the facts of `B08/S1` (`#19`), each with its file.
It maps the acceptance criteria of `B08/S1` to automated controls and the TLA+ safety model.
The plan in `docs/plans/vetro-v1/B08.md` records the decisions of this change.

## Shared non-secret snapshot store

- `apps/ClientApple/WidgetShared/WidgetHostSnapshot.swift` defines `WidgetHostSnapshot`, `WidgetGroupSnapshot`, and `WidgetSnapshotPayload`.
- `WidgetHostSnapshot.stableHostID(forPublicKeyHex:)` derives a deterministic domain-separated SHA-256 RFC 4122 UUID from `publicKeyHex`.
- `WidgetSnapshotPayload` holds display names, group names, power state, and timestamps. It stores zero `publicKeyHex`, PSK, endpoint, or JWT bytes.
- `WidgetSnapshotPayload.boundedForStorage` truncates long display and group names cleanly so snapshot sync stays under 65,536 bytes and drops removed Hosts.
- `WidgetSnapshotPayload.resolveConfiguredHost` and `resolveMediumWidgetHosts` include the configured Mac in small and medium widgets and show unavailable after removal.
- The status widget is a second widget. `docs/reference/b21-s3-mac-status-contract.md` holds its rules.
- `apps/ClientApple/WidgetShared/WidgetSnapshotStore.swift` validates schema version `1`, at most 64 Hosts, at most 64 Device Groups, and at most 65,536 bytes.
- `WidgetSnapshotStore.loadRecovering()` stays strictly read-only in extensions. Only the serialized Client writer replaces corrupt App Group snapshots.
- `AppGroupWidgetSnapshotBackend` uses `UserDefaults(suiteName:)` for `group.uk.co.comonad.vetro`. Release builds never fall back to `UserDefaults.standard`.
- `WorkspaceStore+OSSurfaces.swift` serializes snapshot updates through `enqueueHostKeychainOperation` and reloads WidgetKit timelines and Control Center controls.

## Launch URL allowlist and coordinator

- `apps/ClientApple/WidgetShared/WidgetLaunchRoute.swift` requires the raw authority `connect` or `clean`. It parses only exact lowercase `vetro://connect?host=<UUID>`, `vetro://connect?group=<UUID>` and `vetro://clean?host=<UUID>`.
- `parseLaunchURL` refuses `vetro://pair`, `vetro://cf-access-callback`, encoded actions, empty ports, uppercase schemes or actions, extra query items, fragments, and invalid UUIDs with typed `WidgetLaunchError` values.
- `apps/ClientApple/State/OSSurfaceLaunchCoordinator.swift` keeps one monotonic pending slot with deduplication, latest-wins replacement, and a single drain loop whose slot clears only when its owner exits.
- Live launches start `WorkspaceStore` and `FaceIDLockController` inactive (`initialSceneState: .inactive`) and apply initial `scenePhase` with `.onChange(of: scenePhase, initial: true)`.
- `WorkspaceStore+OSSurfaces.swift`, `WorkspaceStore+OSSurfaceExecution.swift`, and `WorkspaceStore+Receive.swift` keep request-bound tokens through `.welcome` activation.
- Those helpers deduplicate repeat launches while awaiting `.welcome` and cancel superseded connects at once.
- Direct Host launches read only `PairedHostStore`, and every launch rechecks pairing, scene, and lock state before lobby updates or activation.
- `WorkspaceStore+Policy.swift` blocks video frame delivery while `shouldBlockVideoFrames || !isSceneActive` holds.
- Backgrounding, lock generation changes, and Face ID cancellation clear pending launches, increment `cancelEpoch`, and cancel the bound connect token. A tap on a widget or an alert that ends a long interruption arrives before the lock, so it stays and opens after the unlock.
- Same-Host launches keep active Sessions and dismiss prior sheets. A launch with no plan opens the payment page and closes the other sheets.
- Active `.pairing` sessions refuse launches cleanly. Single-Host groups dial directly, and multi-Host groups filter the lobby to `selectedGroupID`.

## Widgets, Control Center, App Intents, and release compliance

- `apps/ClientApple/WidgetShared/VetroControlIntents.swift` defines `LaunchVetroControlIntent` (`supportedModes = .foreground`, `isDiscoverable = false`) shared by `VetroClient` and `VetroWidgets`.
- `apps/ClientApple/Intents/VetroAppIntents.swift` defines app-only `ConnectToHostIntent`, `ConnectToGroupIntent`, and `VetroAppShortcuts` so `VetroWidgets` registers zero duplicate Siri intents.
- All App Intents, App Entities, and `AppShortcuts` metadata strings across `VetroClient` and `VetroWidgets` say computer and omit Apple trademark terms (`ITMS-90626`).
- `apps/ClientApple/AppShortcuts.xcstrings` translates all 4 spoken App Shortcuts phrases across all 9 languages.
- `apps/ClientApple/Widgets/VetroHostWidget.swift` applies `.privacySensitive()` to Home Screen names and renders generic `"Vetro"` text and VoiceOver labels on Lock Screen accessories.
- `apps/ClientApple/Widgets/VetroControlCenterWidget.swift` renders generic `"Vetro"` text and VoiceOver labels in Control Center with zero paired Host names.
- The Connect widget has the name Paired Computer in the gallery of iOS. It shows Ready, Locked or Asleep. When the state is older than 5 minutes, its time shows beside the word. On another day, its date shows too (`WidgetPowerStatusCopy` in `apps/ClientApple/WidgetShared/WidgetHostSnapshot.swift`).
- The Connect widget and its control show the Mac Icon that the person selected. A symbol is no name, so it shows on the Lock Screen too.
- Only the medium size has Lock and Sleep. The small size opens the Mac and has no button.
- `Config/Base.xcconfig` and `project.yml` derive `VetroWidgets` bundle and App Group identifiers with `MARKETING_VERSION = 1.0`, `APPLICATION_EXTENSION_API_ONLY = YES`, and `SKIP_INSTALL = YES`.
- `apps/ClientApple/PrivacyInfo.xcprivacy` declares `CA92.1` and `1C8F.1`. `apps/ClientApple/Widgets/PrivacyInfo.xcprivacy` declares `1C8F.1` with zero tracking and zero collected data.
- `scripts/verify-client-release-archive.sh` and `scripts/check-client-localizations.sh` audit `VetroClient.app` and `PlugIns/VetroWidgets.appex` across App Intents `ITMS-90626` compliance, 9 locales, dSYM symbols, and heavy framework exclusions. `apps/ci_scripts/ci_post_xcodebuild.sh` runs `--signed-archive` to audit embedded signed entitlements on Xcode Cloud.

## Acceptance criteria

- Corrupt or oversized App Group JSON and concurrent Host edits return typed errors, reconcile on launch, and reload widgets [criterion:OSSURF-1].
- Release never falls back to `UserDefaults.standard`, build settings derive extension and App Group identifiers, and signed Release entitlements omit `get-task-allow` [criterion:OSSURF-2].
- Snapshots use a deterministic domain-separated UUID with zero secret or `publicKeyHex` bytes and drop removed Hosts [criterion:OSSURF-3].
- Cold launch awaits Keychain hydration and active scene before dialing, and locked Keychain errors dial zero routes [criterion:OSSURF-4].
- While `shouldBlockVideoFrames || !isSceneActive` holds, zero desktop frames render and zero Sessions activate before active unlock [criterion:OSSURF-5].
- Backgrounding, lock changes, and Face ID cancellation clear pending launches and cancel only the bound connect token. A launch that ends a long interruption waits for the unlock [criterion:OSSURF-6].
- Same-Host launches keep active Sessions, dismiss prior sheets, and refuse while `.pairing` is active [criterion:OSSURF-7].
- Live Keychain lookup enforces removed Hosts, empty or multi-Host Device Group lobby filtering, also with no plan [criterion:OSSURF-8].
- A single monotonic slot deduplicates repeats, applies latest-wins across `A -> B -> A`, and returns locked `AppIntent.perform()` promptly [criterion:OSSURF-9].
- Disallowed routes, uppercase schemes, extra query items, and invalid URLs fail with typed errors and start zero dials [criterion:OSSURF-10].
- Lock Screen and Control Center text plus VoiceOver emit generic `"Vetro"` only, and Home Screen names use `.privacySensitive()` [criterion:OSSURF-11].
- Short authenticated Noise connections (`0x04`) run Lock and Sleep without opening a Session, and enforce `requiresAuthentication` plus Face ID lock and locked Keychain refusal. The Connect widget shows the symbol of its Mac, and the time of each state that is older than 5 minutes [criterion:OSSURF-12].
- Release audits pass for `VetroClient.app` and `PlugIns/VetroWidgets.appex` across `1C8F.1`, version `1.0`, 9 locales, signed entitlements, and zero heavy frameworks [criterion:OSSURF-13].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| OSSURF-1 | `widget-snapshot-write-boundary` | `apps/ClientAppleTests/WidgetSnapshotStoreTests.swift` | "Failed writes preserve prior snapshots and corrupt JSON recovers" |
| OSSURF-1 | `os-surface-cold-launch-hydration` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Cold launch awaits hydration and reconciles corrupt snapshots" |
| OSSURF-2 | `widget-snapshot-write-boundary` | `apps/ClientAppleTests/WidgetSnapshotStoreTests.swift` | "Failed writes preserve prior snapshots and corrupt JSON recovers" |
| OSSURF-2 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient and VetroWidgets Release archive verified" |
| OSSURF-3 | `widget-snapshot-zero-secrets` | `apps/ClientAppleTests/WidgetSnapshotStoreTests.swift` | "Stable host UUID is deterministic with zero publicKeyHex or secrets" |
| OSSURF-3 | `widget-snapshot-and-lockscreen-safety` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` | "Lock Screen and Control Center hide Host and Group names" |
| OSSURF-4 | `os-surface-cold-launch-hydration` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Cold launch awaits hydration and reconciles corrupt snapshots" |
| OSSURF-4 | `os-surface-locked-keychain` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Locked Keychain read failure dials zero routes and reports error" |
| OSSURF-5 | `os-surface-faceid-gating` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Locked launch defers across Face ID prompt until active unlock" |
| OSSURF-6 | `os-surface-background-cancel` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Background and Face ID cancel clear pending launches and abort dials" |
| OSSURF-6 | `os-surface-after-interruption` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests+Hardening.swift` | "A tap that ends a long interruption waits for the unlock" |
| OSSURF-7 | `os-surface-same-host-and-pairing` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Same-Host launch keeps Session, dismisses sheets, refuses pairing" |
| OSSURF-8 | `os-surface-live-keychain-and-tier` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Live Keychain enforces removed Host and group filter with no plan" |
| OSSURF-9 | `os-surface-monotonic-latest-wins` | `apps/ClientAppleTests/OSSurfaceLaunchCoordinatorTests.swift` | "Single monotonic slot deduplicates and applies latest-wins" |
| OSSURF-9 | `os-surface-intent-locked-prompt-return` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` | "Locked AppIntent.perform returns promptly" |
| OSSURF-10 | `widget-invalid-launch-refused` | `apps/ClientAppleTests/WidgetSnapshotStoreTests.swift` | "Launch URL allowlist refuses bad or disallowed routes" |
| OSSURF-11 | `widget-snapshot-and-lockscreen-safety` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` | "Lock Screen and Control Center hide Host and Group names" |
| OSSURF-12 | `short-noise-power-action` | `Tests/NetworkAdaptersTests/ShortNoisePowerActionTests.swift` | "QUIC Lock and Sleep preserve an active Session" |
| OSSURF-12 | `host-short-noise-power-action` | `apps/HostMacTests/HostShortPowerActionTests.swift` | "No-Session short Noise Lock and Sleep run with 0 Sessions" |
| OSSURF-12 | `os-surface-power-intents` | `apps/ClientAppleTests/VetroPowerIntentsTests.swift` | "Power intents enforce requiresAuthentication, Face ID lock, locked Keychain, and view-only refusal with 0 desktop frames" |
| OSSURF-12 | `widget-power-staleness` | `apps/ClientAppleTests/VetroPowerIntentsTests.swift` | "Widget power state shows its time after 5m and preserves prior snapshot" |
| OSSURF-12 | `widget-power-time`, `widget-power-midnight` | `apps/ClientAppleTests/VetroPowerIntentsTests.swift` | "A state shows its time after 5 minutes, and later also its date" and "The Connect widget changes at midnight only when a Mac has a state" |
| OSSURF-12 | `widget-own-symbol` | `apps/ClientAppleTests/VetroPowerIntentsTests.swift` | "The Connect widget and its control show the symbol of the Mac" |
| OSSURF-13 | `client-version-1-0` | `apps/ClientAppleTests/VetroClientSmokeTests.swift` | "VetroClient declares its Bonjour service and version 1.0" |
| OSSURF-13 | `client-privacy-manifest` | `apps/ClientAppleTests/ClientReleaseComplianceTests.swift` | "PrivacyInfo.xcprivacy declares required-reason APIs and zero tracking" |
| OSSURF-13 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient and VetroWidgets Release archive verified" |
| OSSURF-13 | `client-release-audit-isolation` | `scripts/verify-client-release-archive.sh` | "VetroClient and VetroWidgets Release archive verified" |
| OSSURF-13 | `client-localization-export` | `scripts/check-client-localizations.sh` | "VetroClient and VetroWidgets Release localizations verified" |
| OSSURF-13 | `siri-app-intents-itms-90626` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` | "App Intents and AppShortcuts metadata omit Apple trademark terms" |

## Formal model

- `formal/OSSurfaceLaunchSafety.tla` and `formal/OSSurfaceLaunchSafety.cfg` model separate claim, dial, hello, delayed welcome, supersede, stale completion, rollback, hydration, Face ID prompt deactivation, and background cancellation with `MaxSeq = 3`.
- TLC verifies `TypeOK`, `NoFrameBeforeUnlockOnSurfaceLaunch`, `NoStaleCancellationOfNewerDial`, `BackgroundSceneBlocksWhenLockEnabled`, `BackgroundClearsPendingAndCancelsDial`, and `MonotonicLatestWinsOrder`.
- Seven negative controls in `.astack/proof/b08-s1-os-surfaces.json` verify that each injected defect breaks its invariant.
