# B20/S13 Problem Texts Contract

This document gives the rules for each error text on the phone (`#262`).

## Rules

- An error text has two sentences. The first says what happened, and the second gives one next step that works from here.
- A text uses no name of a protocol, a key or a part of the code. `InternalWords` in `apps/ClientAppleTests/ProblemTextTests.swift` holds the forbidden words.
- A text calls the computer the Mac and the phone this device. It never blames the person.
- A name that the person copies from another product stays, such as Service Token.
- The sign-in button keeps the text "Sign in to your tailnet", because the owner chose it until Tailscale answers on brand text (`B10` D19).
- A setting or a key of Vetro for Mac keeps its English name in each language, because the Mac app is in English.
- A refusal by the Mac names View-Only and Accessibility, because the Mac gives one answer for both (`ControlRefusal`).
- A failed connection gives the text of its cause, the same as Connection Check (`ConnectionProblem`). A route that the phone could not try hides no answer of an earlier route. A reconnection gives the text of its last cause.
- An answer outside the encrypted channel can come from any device on the network. So its text never asks for a new pairing. For an answer that only another key explains, the text sends the person to Devices on the Mac.
- A Quick Tunnel tells the phone that it ended before the encrypted channel starts. The phone trusts this only through the tunnel, because the certificate of Cloudflare protects that connection. The same answer on another route counts as a failed connection.
- A file that never left the phone names its own cause (`UnsentFileReason`). A quick action names what Cloudflare or Tailscale refused. It also says that Tailscale does not reach the Mac, that the Mac cannot read its paired devices, or that a Quick Tunnel ended. A quick action that stops because the person leaves says so, and it names App Lock only when App Lock is on.
- The names and descriptions of the Siri, widget and Control Center actions say computer. App Store Connect refuses Mac, iPhone and other Apple names there (`ITMS-90626`).

## Raw errors

- The app shows a raw error value only in Settings, Diagnostics, under Last Technical Error (`apps/ClientApple/State/SupportDetail.swift`).
- `WorkspaceStore.showProblem(_:causedBy:)` shows the text and keeps the raw value in memory. The value goes away after a good connection and with the app.

## Places

| Family | Source |
|---|---|
| Routes and pairing | `RouteDiagnosticCopy.swift`, `ClientPairingError.swift`, `QRScannerAdapter.swift` |
| Cloudflare | `CloudflareAccessWebSignIn.swift`, `CloudflareAuthSheetView.swift` |
| Tailscale | `TailnetReachSummary.swift`, `TailnetPage.swift` |
| Connection and saved data | `ConnectionProblem.swift` |
| Displays and windows | `WorkspaceStore+DisplayFocus.swift` |
| Files and clipboard | `ClientFileDropSender.swift`, `ClientPasteboard.swift` |
| Power, wake, widgets and Siri | `VetroPowerIntents.swift`, `VetroWakeCoordinator.swift`, the widget catalog |
| Care and update | `WorkspaceStore+Care.swift`, `WorkspaceStore+HostUpdate.swift` |
| Dictation and App Lock | `OnDeviceDictationEngine.swift`, `BiometryPresentation.swift` |

The type names of the Siri intents stay, so the saved shortcuts of a person continue to work.

## Limits

- `#238` gives the texts for a blocked Mac and for an ended Session. Six old texts stay in the list of allowed texts until that change is on the same branch.
- No person who does not know Vetro explained five errors yet.

## Acceptance criteria

- Given each reason of a route, a file, a display, a power request or a wake, then the text has 2 sentences [criterion:TEXT-1].
- Given a raw error, then 0 texts show it, and Diagnostics shows it until a good connection [criterion:TEXT-2].
- Given nine languages, then 0 texts hold an internal word, and a planted word fails [criterion:TEXT-3].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| TEXT-1 | `problem-table`, `problem-connection`, `problem-no-answer`, `problem-saved-data`, `problem-remove-app`, `problem-unsent-file`, `problem-quick-action`, `problem-stopped-action`, `problem-earlier-answer`, `problem-late-picture` | `apps/ClientAppleTests/ProblemTextTests.swift` |
| TEXT-1 | `problem-reconnect`, `problem-reconnect-route`, `problem-unused-tailscale` | `apps/ClientAppleTests/ReconnectCauseTests.swift` |
| TEXT-1 | `problem-typed-address` | `apps/ClientAppleTests/ClientPairingTests+ApprovalWait.swift` |
| TEXT-1 | `quick-action-phone-cause` | `Tests/NetworkAdaptersTests/QuickActionRouteTests.swift` |
| TEXT-1 | `biometry-lockout` | `apps/ClientAppleTests/BiometryPresentationTests.swift` |
| TEXT-2 | `problem-no-raw-error`, `problem-lost` | `apps/ClientAppleTests/ProblemTextTests.swift` |
| TEXT-3 | `text-internal-names`, `text-planted-word`, `problem-path-words` | `apps/ClientAppleTests/ProblemTextTests.swift` |
