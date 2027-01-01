# Client VoiceOver and Nine-Language Localization Contract

This document gives the facts of the Client VoiceOver and localization code, each with its file.
It maps the `B16/S2` criteria for issue `#61` to automated controls.
`CONTEXT.md`, `docs/plans/vetro-v1/B16.md`, ADR 0003, and ADR 0004 record the decisions of this change.

## String Catalogs and languages

- `project.yml` sets `developmentLanguage` to `en-GB` and sets `CFBundleLocalizations` to nine languages (`en-GB`, `zh-Hans`, `ja`, `ko`, `de`, `fr`, `es`, `pt-BR`, `it`).
- `apps/ClientApple/Localizable.xcstrings` holds all Client UI, model, error, gesture guide, and VoiceOver strings in all nine languages.
- `apps/ClientApple/InfoPlist.xcstrings` holds all four iOS permission usage strings in all nine languages.
- `apps/ClientApple/Localizable.xcstrings` and `apps/ClientApple/InfoPlist.xcstrings` contain zero self-build words and zero external web URLs (`D9`).
- Legal addresses for `#76` stay outside the String Catalogs.
- `scripts/check-client-texts.py` reads the code of the Client, of the widgets and of `apps/Shared`, except its Mac parts. It finds each localized text that has no key in the catalog of its target.
- The script needs no build. It fails when it does not find its planted texts. It also fails when a known text is in the code and it does not see the use.
- When the code shows a number or a `String` in a text, the key must have `%lld` or `%@` at that place. An exception has its reason in the script.
- `apps/ClientAppleTests/StringCatalogTests.swift` audits both catalogues for language coverage, placeholders, plural forms, usage descriptions, and forbidden words.

## Typed reasons and model localization

- `Sources/NetworkAdapters/ConnectionCheckEngine.swift` and `Sources/NetworkAdapters/ConnectionCheckStaggeredProbe.swift` return typed `RouteAuthFailureReason` and `RouteUnreachableReason` values with zero English sentences (`D6`).
- `apps/ClientApple/State/RouteDiagnosticCopy.swift` maps every `TransportRoute`, `RouteDiagnosticStatus`, `RouteUnreachableReason` and `RouteAuthFailureReason` value to a `LocalizedStringResource`. `apps/ClientApple/State/SessionEnd.swift` maps every `RevokeSessionReason` value.
- Client models in `State/`, `Pairing/`, `Security/`, `Billing/`, `Clipboard/`, `Dictation/`, `FileDrop/`, `Input/`, and `UI/` expose user-facing text as `LocalizedStringResource` values (`D7`).
- `apps/ClientApple/Billing/StoreKitUpgradeCopy.swift` maps StoreKit product, upgrade prompt, and purchase failure copy to `LocalizedStringResource` values.

## Session VoiceOver accessibility

- `apps/ClientApple/UI/WorkspaceAccessibilityCopy.swift` holds shared localized VoiceOver labels, values, and View-Only Mode hints for Session controls.
- `IndirectPointerCaptureUIView` exposes one VoiceOver element (`workspace.videoSurface`) that names the Mac and allows direct interaction (`D8`).
- `VideoDisplaySurfaceView` and `PredictedCursorIndicatorUIView` hide raw display and cursor subviews from VoiceOver.
- `TrackpadControlUIView` exposes `workspace.trackpadSurface` with label `"Trackpad"`, direct interaction, and a View-Only Mode unavailable hint (`D8`).
- `MacKeyboardView`, `MacKeyboardKeyFace`, `ToolFanView`, `MacPanelView`, `ShortcutBarView`, and `ResourceSheetView` give every control a VoiceOver label, trait, and View-Only Mode hint when input is unavailable.
- `apps/ClientAppleUITests/VoiceOverUITests.swift` runs `performAccessibilityAudit` across trackpad, keyboard, full-screen, View-Only Mode, and sheet states with zero issues.
- `apps/ClientAppleUITests/AnswerVoiceOverUITests.swift` does the same for the requests, a followed window, Ask and a prompt of macOS.

## Release export audit

- `scripts/check-client-localizations.sh` defines `checkLocalizations`, builds a Release `VetroClient` archive, and audits the compiled `.app` bundle.
- The script checks that `CFBundleDevelopmentRegion` is `en-GB`, that `CFBundleLocalizations` lists all nine languages, and that all nine `.lproj` directories exist.
- The script scans every compiled `.strings` and `.stringsdict` file in all nine `.lproj` directories for zero self-build words and zero web URLs.
- The script runs negative controls for a missing `.lproj` directory, a planted self-build word, and a planted web URL before it passes.

## Acceptance criteria

- Both String Catalogs supply non-empty values in all nine languages with matching placeholders, plural forms, usage strings, and zero self-build words. Adapter reasons stay typed [criterion:CATALOG-1].
- Each localized text in the Release code of the Client and the widgets has its key in the catalog of its target [criterion:CATALOG-2].
- Given a language, each number with a unit on a page of the Client has the form of that language [criterion:NUMBER-1].
- Every Session control gives VoiceOver a label, a trait, and a View-Only Mode hint. The audit finds zero issues and fails on unlabeled controls [criterion:VO-1].
- The Release `VetroClient` archive contains all nine `.lproj` directories with zero self-build words or web URLs, and negative controls fail on planted defects [criterion:EXPORT-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| CATALOG-1 | `client-string-catalog` | `apps/ClientAppleTests/StringCatalogTests.swift` | "Bundle declares en-GB development language and 9 CFBundleLocalizations" |
| CATALOG-1 | `client-connection-check-typed-reasons` | `Tests/NetworkAdaptersTests/ConnectionCheckEngineLocalizationTests.swift` | "ConnectionCheckEngine emits typed reasons" |
| CATALOG-1 | `client-route-and-revoke-copy` | `apps/ClientAppleTests/RouteDiagnosticCopyTests.swift` | "Each end of a Session has its own localized sentence" |
| CATALOG-1 | `client-texts-own-language`, `mac-tile-group-name` | `apps/ClientAppleTests/StringLanguageTests.swift` | "No two languages of a text are exchanged" |
| CATALOG-2 | `client-text-keys` | `scripts/check-client-texts.py` | "blind_spots" |
| NUMBER-1 | `resource-number-language` | `apps/ClientAppleTests/NumberLanguageTests.swift` | "resourcesFollowTheLanguage" |
| NUMBER-1 | `client-number-language` | `apps/ClientAppleTests/NumberLanguageTests.swift` | "zoomAndTimesFollowTheLanguage" |
| VO-1 | `client-voiceover-audit` | `apps/ClientAppleUITests/VoiceOverUITests.swift` | "VoiceOverUITests" |
| VO-1 | `answer-voice-audit` | `apps/ClientAppleUITests/AnswerVoiceOverUITests.swift` | "AnswerVoiceOverUITests" |
| VO-1 | `client-voiceover-direct-interaction` | `apps/ClientAppleTests/VoiceOverAccessibilityTests.swift` | "Video and trackpad allow direct interaction and view-only hints" |
| EXPORT-1 | `client-localization-export` | `scripts/check-client-localizations.sh` | "checkLocalizations" |

## Formal model

- `formal/ClientWorkspaceSafety.tla` models workspace focus, active Session state, View-Only Mode transitions, held keys, and active drags.
- `NoForwardingWhilePausedOrDisconnected`, `NoHeldKeysWhenBlurredOrDisconnected`, and `NoStuckDragWhenBlurredOrDisconnected` hold across disconnect, blur, and View-Only Mode transitions.
- The TLA+ model omits String Catalog JSON structure, VoiceOver element trees, and compiled `.lproj` bundle layouts. The automated catalogue, VoiceOver UI, and Release export controls verify those details.
