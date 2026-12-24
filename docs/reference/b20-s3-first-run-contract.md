# B20/S3 First Run Contract

This document gives the rules from the first start of the Client to the first live picture (`#241`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decisions D22 to D24. ADR 0001 holds the key exchange, and nothing here changes it.

## First screen

- With no paired Mac, the Client shows two steps: get Vetro for Mac, then open Pair Device. One button, Scan the Code, opens the scanner (`apps/ClientApple/UI/Macs/FirstMacView.swift`).
- With one or more paired Macs, a plus button adds the next one. No second button does the same.
- A Mac that the Client finds on the network shows with its name until the person pairs it (`apps/ClientApple/State/NearbyMacs.swift`). The Client compares the first 16 characters of the key.
- A tap on a found Mac opens the scanner with that name in the title. Any device on the network can send a name, so the name gives no trust.

## Scan

- The scanned code decides which Mac pairs. The Client saves the name and the key from the code.
- A `vetro://pair` address from the Camera app or a web page opens the scanner and nothing more. The Client uses no value from it. During a Session, the address does nothing.
- The Client shows 6 digits only when the Mac asks for them. This is so for manual details, and for a code with a temporary Cloudflare address.
- Each failure has one sentence with the next step, in 9 languages (`ClientPairingError.sentence(for:)`). Only the page for manual details uses the names of keys.
- After a failure, the camera scans again.

## After the scan

- The sheet closes, and the Session opens with no tap (`PairingAttempt`, `WorkspaceRootView.presentPendingSheet`).
- When the person closes the sheet during the pairing, no Session opens later. The Mac can stay in the list, because the pairing can end first.
- When App Lock starts, the sheet closes, and no Session opens behind the lock.
- The Client offers the Tailscale sign-in on the first screen and in Mac Details, not after the scan.

## Pair Device on the Mac

- The sheet names a missing permission above the code: Screen Recording first, then Accessibility. The line is the same as the status line of the window.
- The button of that line asks macOS for the permission and then opens the right list in System Settings. macOS adds the app to the list only after that request.
- After a new device pairs, the sheet says so and makes no new code. Pair Another Device makes one.
- When a known device connects while a code shows, the sheet makes a new code, as before.

## Limits

- The Client does not notice when a person refuses Local Network. The sentence for an unreached Mac names the setting.
- iOS asks for Local Network at the first start, before a person taps something.
- The first screen names the website and shows no address. The owner decides about the address.
- Nobody counted the taps with a new person yet. By the code, the path has 3 taps on the phone, and iOS asks for 2 of them.

## Acceptance criteria

- Given a finished scan, then the Session opens with 0 more taps [criterion:FIRST-OPEN-1].
- Given a closed sheet or App Lock, then no Session opens later [criterion:FIRST-STOP-1].
- Given a pairing failure, then one plain sentence says what happened and the next step, in 9 languages [criterion:FIRST-WORDS-1].
- Given a code that needs no check on the Mac, then the phone shows no digits [criterion:FIRST-DIGITS-1].
- Given a found Mac or an address, then only the scanned code starts a pairing [criterion:FIRST-TRUST-1].
- Given a Mac with a missing permission, then the sheet names it before the scan [criterion:FIRST-PERMIT-1].
- Given a paired device, then the Mac makes 0 new codes until someone asks for one [criterion:FIRST-CODE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| FIRST-OPEN-1 | `client-pair-opens-session`, `client-pair-scan-again` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-OPEN-1 | `client-pair-root` | `apps/ClientAppleTests/ClientTailnetJoinTests.swift` |
| FIRST-STOP-1 | `client-pair-close-no-session` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-WORDS-1 | `client-setup-plain-words`, `client-setup-plain-texts` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-DIGITS-1 | `client-code-only-when-asked` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-TRUST-1 | `client-nearby-macs`, `client-pair-address` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-PERMIT-1 | `host-pair-permission`, `host-pair-permission-ask` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |
| FIRST-CODE-1 | `host-pair-no-new-code` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |

## Walk with a new person

| Step | Action | Expected |
|---|---|---|
| 1 | Use a Mac with no permission for Vetro and a phone with no Vetro. Install both apps. | The Mac names Screen Recording in Pair Device. |
| 2 | Click Open System Settings. | macOS lists Vetro for Mac. |
| 3 | Scan the code. A second person counts taps and questions. | 3 taps or fewer, 0 questions, and the live picture shows. |
| 4 | Look at the Mac. | The sheet says that the device is paired, and it shows no code. |
| 5 | Scan the code with the Camera app of a second phone. | Vetro opens its scanner. |

## Formal model

`formal/FirstRun.tla` has the sheet, the pairing, the lock, the Session and the code on the Mac.
