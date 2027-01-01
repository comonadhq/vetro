# B20/S3 First Run Contract

This document gives the rules from the first start of the Client to the first live picture (`#241`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decisions D22 to D24. ADR 0001 holds the key exchange, and nothing here changes it.

## First screen

- With no paired Mac, the Client shows one line about the same Wi-Fi and two steps (`apps/ClientApple/UI/Macs/FirstMacView.swift`). The first step opens an address on the Mac. The second step follows the setup of the Mac until it shows a code. This step also names Pair Device, because a Mac with a finished setup shows no code by itself. One button, Scan the Code, opens the scanner. A quiet button below it, Try a Sample Mac, opens a drawn Mac for a person with no Mac near them (`docs/reference/sample-mac-contract.md`).
- On a wide iPad, the steps and the button stay together in the middle of the screen. A narrow window and the largest text sizes keep the button at the bottom.
- The first step shows the address `vetro.comonad.co.uk/mac` as text. Send to Mac opens the share sheet of iOS with that address, for example for AirDrop (`MacSetupCard`). After AirDrop, Messages or Mail sent the address, the step has a check mark until a Mac is paired. Each other action gives no check mark, for example Copy, Add to Reading List or the extension of an app. iOS does not say if such an action reaches another device.
- On a Mac, the address starts the download. On each other device, it shows a page with no guide and no source link (`apps/website/src/app/mac/page.tsx`).
- With one or more paired Macs, a plus button adds the next one. No second button does the same.
- A Mac that the Client finds on the network shows with its name until the person pairs it (`apps/ClientApple/State/NearbyMacs.swift`). The Client compares the first 16 characters of the key.
- With no paired Mac, a found Mac takes the place of the two steps. Set Up Another Mac shows the steps below it.
- A tap on a found Mac opens the scanner with that name below the title. Any device on the network can send a name, so the name gives no trust.
- Vetro for Mac is in English only. So each language of the Client keeps the names `Pair Device` and `Copy Pairing Link`.

## Local Network

- With no paired Mac, the Client does not search at the start. The search starts after the first tap on Send to Mac or Scan the Code, and iOS then asks (`WorkspaceStore.askForLocalNetwork()`). While iOS asks, one line on the page explains the question.
- After the first answer, or with a paired Mac, the search starts with the app.
- iOS can block the search before the person answers. So the Client reports a refusal only after a quiet second with the app in front (`LocalNetworkAccess`).
- After a refusal, one card names the setting and opens the Settings app. With a paired Mac, the card shows only when a Mac does not answer, and not on cellular. So the card is also absent for a Mac on the hotspot of this device.
- At each return to the app after a refusal, the Client starts a new search. The card goes away when iOS allows it.
- The waiting line, the refusal and the second try are the same for a scan, a pasted link and typed details.
- A code waits while iOS asks, so the question uses no time of the connection. After a refusal, a code with only a local address ends at once. The same code runs again by itself when the person allows the network and the code is still valid. After a change of a typed value, nothing runs again by itself, and the person taps Pair Manually.

## Scan

- The scanned code decides which Mac pairs. The Client saves the name and the key from the code.
- After a valid code, the camera picture stops and gets darker. The square shows the name from the code and `Pairing...`. It says `paired` only after the Mac proved its key. A failure stands below the square, so the square does not move (`PairingScannerView`).
- With no permission for the camera, the page opens the Settings app with one button. With no camera, it opens the page for a pasted link (`CameraAccess`).
- A `vetro://pair` address from the Camera app or a web page opens the scanner and nothing more. The Client uses no value from it. During a Session, the address does nothing.
- The address closes another open sheet, for example Settings. An open scanner stays, and its pairing continues.
- The Client shows 6 digits for manual details, for each pasted text, and on the route of a temporary Cloudflare address. For a scanned code on each other route, it shows none.
- A pasted link has the trust of typed details and not the trust of a scan, because a link can go through a chat. The Mac makes this link only for its manual ticket, and the person compares the 6 digits. The Client reads the clipboard only when the person taps the Paste button of iOS.
- On each route except a temporary Cloudflare address, the ticket decides if the Mac asks for the 6 digits. The text of the code for the camera has the trust of a scan, also when a person pastes it. Only a person with a picture of that code has its text, and the scanner takes such a picture with no question too. So on these routes the phone shows the digits for a moment, and the Mac pairs with no click. On a temporary Cloudflare address, the Mac always asks.
- Only a hand on the Mac approves a new device. The Mac refuses a click that a program sent, and its row says so (`HostSessionController.approvePairing(_:by:)`). A press by VoiceOver or Switch Control counts as a hand.
- Each failure has one sentence with the next step, in 9 languages (`ClientPairingError`). Only the page for manual details uses the names of keys.
- Typed details have their own sentences for an old key and for details that the Mac refuses.
- The first answer from the Mac is the reason that the person sees. A failure on a later route does not replace it (`PairingRouteResults`).
- A refused Tailscale account is not such an answer, because another route can still work. So the Cloudflare sign-in comes before it.
- Only an unreached Mac, or a Mac that refuses the Tailscale account, offers the Tailscale sign-in.
- A failure stops the camera, and one tap on Scan the Code starts it again (`PairingScan`). So the reason and an open sign-in sheet stay.
- Two codes run again with no tap: a code that waits for Tailscale, and a code that waits for Local Network. After the person leaves Enter Details, the details or the link from that page do not run again after a change of Local Network. A pasted link keeps its mark in both cases, so it still shows the 6 digits. The open sheet uses it again by itself when Tailscale is ready. Until then, the camera is off, and one card gives the next step. For an unreached Mac, it names the Wi-Fi and offers the sign-in. For a refused account, it names the account. A failure of typed details shows only on its own page.
- When the sign-in takes longer than the code lasts, the page says that the sign-in worked and asks for the new code. This is no failure.
- After a code that can never work, the camera continues and ignores that code. Such a code is too old, or it is not from Vetro.

## After the scan

- The sheet closes. With an open plan or in a self-build, the Session then opens with no tap (`PairingAttempt`, `WorkspaceRootView.presentPendingSheet`).
- With no plan, the payment page opens in place of the Session. It first says that the Mac is paired. After the purchase, the Session opens with no tap (`docs/reference/b11-s3-payment-page-contract.md`).
- When the person closes the sheet during the pairing, no Session opens later. The Mac can stay in the list, because the pairing can end first.
- When App Lock starts, the sheet closes, and no Session opens behind the lock. After the unlock, Enter Details opens again with its values, and it pairs only after a tap. The scanner does not open again (`docs/reference/privacy-level-contract.md`).
- A code that waits for Tailscale ends with the sheet. The next sheet starts with no code.
- The card of the Mac has the quiet line about its Wi-Fi from the pairing on. The offer of the device waits for the first Session (`docs/reference/b20-s10-first-screen-macs-contract.md`).

## Pair Device on the Mac

- The setup window owns the first Pairing (ADR 0035). Pair Device is for each later device and shows the same code page.
- The code page has the code at the left and three numbered lines at the right. It shows no address and no countdown. The code still changes by itself after 2 minutes.
- Three quiet questions help: another network, no Vetro on the phone, and no camera.
- With no camera, the Mac gives Copy Pairing Link for the manual ticket only. The phone and the Mac then show the 6 digits. A ticket that ended gives no link, and the button says Copied only for a link in the clipboard. The link leaves the clipboard when its ticket ends. `VetroKeeper` waits for that end too, so a link also goes after Force Quit. A later copy of the person stays. The single values stay below Type It Instead.
- The page names a missing permission above the code: the screen first, then control. The status line of the window has the same text after a pairing.
- The first click for Screen Recording only asks macOS. A later click asks again and opens the list, because macOS asks only one time. The click for control asks and opens the list together. The Permissions pane and Ask use the same steps.
- On macOS 27.3 the text names the list and the choice for all apps (`docs/reference/accessibility-permission-contract.md`).
- macOS gives Screen Recording only to a new start of the app. After a request, the next start shows the page that asked, one time: Pair Device, or Permissions when the screen is allowed now. An open setup comes back at each start.
- The wish to come back to Pair Device stays after Close, while no device is paired. A new pairing ends it.
- An open sheet does not stop a quit of the Mac app. Without this rule, macOS cannot restart it.
- After a new device pairs, the sheet names it and makes no new code. With no Session it says to finish on the phone, and Pair Another Device makes a new code. In a Session it has the practice field.
- While a device controls the Mac, no code exists, because the picture of the Session can show the sheet. The sheet names that device, and End Session ends its Session. The next code comes after that.
- When a Session starts while a code shows, that code ends at once. After the Session, the sheet makes a new code.
- End Session gives the device the reason that another device takes the Mac. So the Client does not connect again by itself.
- A pairing uses its code when the phone proves the secret of the code (`docs/reference/first-message-contract.md`). The arbiter reports this, and the sheet hides the code and its buttons until the pairing ends. It shows the question of an approval, or that a device is pairing.
- When that pairing fails, the arbiter reports it, and the sheet makes the next code at once. A second use of the same code makes no new code.
- Only one device controls the Mac. While a Session is open, the page after a pairing also names that device.
- The status line counts a new device at once.

## Limits

- iOS gives no direct answer about Local Network, and the simulator does not ask. Only a real iPhone and a real iPad show the question, its order after the camera question and the refusal.
- The phone does not see which ticket a pasted text has. A mark in the address gives no protection, because each person with the text can draw the code again and scan it.
- An update of an app that already has the permission shows the line about the question for a moment one time.
- When the first connect fails after the scan, the first screen shows the present text of a connect error. `B20/S13` gives it a next step.
- The simulator has no camera, and no test restarts the Mac app. The walk does both.
- Nobody counted the taps with a new person yet. By the code, the path has 3 taps on the phone, and iOS asks for 2 of them. A purchase adds more taps.

## Acceptance criteria

- Given no paired Mac, then the first page names the address for Vetro for Mac and sends it with one button [criterion:FIRST-ADDRESS-1].
- Given no paired Mac, then the page names the Wi-Fi and both steps, and its title is in the middle. On an iPad, the button is directly below the steps [criterion:FIRST-PAGE-1].
- Given a new person, then iOS asks for Local Network only after their first tap. Given a refusal, then the page opens the Settings app with 1 tap, and the same code runs after the return [criterion:FIRST-NETWORK-1].
- Given a camera that is off or missing, then the page gives 1 way on. Given a read code, then the page names its Mac at once [criterion:FIRST-SCAN-1].
- Given a connection that takes 4 seconds, then the page asks if the Mac is awake [criterion:FIRST-WAIT-1].
- Given a finished scan and an open plan or a self-build, then the Session opens with 0 more taps. With no plan, the payment page opens, and the Session opens after the purchase [criterion:FIRST-OPEN-1].
- Given a closed sheet, App Lock, or a closed payment page with no purchase that waits for approval, then no Session opens later. A pairing also ends a Session that opened under its page [criterion:FIRST-STOP-1].
- Given a pairing failure, then one plain sentence says what happened and the next step, in 9 languages [criterion:FIRST-WORDS-1].
- Given a scanned code that needs no check on the Mac, then the phone shows no digits. A pasted text always shows them. The Mac asks for its manual ticket, and for each ticket on the route of a temporary Cloudflare address. Only a hand on the Mac can answer yes [criterion:FIRST-DIGITS-1].
- Given a found Mac or an address, then only the scanned code starts a pairing [criterion:FIRST-TRUST-1].
- Given a Mac with a missing permission, then the page names it before the scan [criterion:FIRST-PERMIT-1].
- Given a phone with no camera, then the Mac gives one link of a ticket that needs the 6 digits. The link leaves the clipboard with its ticket [criterion:FIRST-LINK-1].
- Given a paired device, then the Mac counts it and makes 0 new codes until someone asks for one [criterion:FIRST-CODE-1].
- Given a failed pairing, then the phone sends no code before a tap, unless it waits for Tailscale or for Local Network. The Mac shows a new code [criterion:FIRST-RETRY-1].
- Given a device that controls the Mac, then the sheet names it and shows no code. After the Session, it shows a new code [criterion:FIRST-BUSY-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| FIRST-ADDRESS-1 | `client-mac-address` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-PAGE-1 | `first-page-title`, `first-page-steps`, `first-page-found`, `first-page-sent`, `first-page-share`, `first-page-ipad` | `apps/ClientAppleTests/FirstMacPageTests.swift` |
| FIRST-PAGE-1 | `first-run-voiceover`, `first-run-large-text` | `apps/ClientAppleUITests/FirstRunUITests.swift` |
| FIRST-NETWORK-1 | `client-network-after-tap`, `client-network-refused`, `client-network-pairing`, `client-network-return`, `client-network-edited`, `client-network-left` | `apps/ClientAppleTests/LocalNetworkTests.swift` |
| FIRST-NETWORK-1 | `first-run-network-after-tap` | `apps/ClientAppleUITests/FirstRunUITests.swift` |
| FIRST-NETWORK-1 | `local-network-state` | `Tests/NetworkAdaptersTests/BonjourAccessTests.swift` |
| FIRST-NETWORK-1 | `client-cloudflare-edited` | `apps/ClientAppleTests/ClientCloudflareTests.swift` |
| FIRST-SCAN-1 | `scanner-face`, `client-pair-no-camera`, `client-pair-found`, `client-pair-back` | `apps/ClientAppleTests/FirstMacPageTests.swift` |
| FIRST-WAIT-1 | `connecting-help` | `apps/ClientAppleTests/FirstMacPageTests.swift` |
| FIRST-OPEN-1 | `client-pair-opens-session` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-OPEN-1 | `client-pair-root` | `apps/ClientAppleTests/PairingSheetTests.swift` |
| FIRST-STOP-1 | `client-pair-close-no-session` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-STOP-1 | `client-pair-close-forgets`, `client-pair-lock` | `apps/ClientAppleTests/PairingSheetTests.swift` |
| FIRST-STOP-1 | `client-pair-lock-typed` | `apps/ClientAppleTests/PagesOverLockTests.swift` |
| FIRST-STOP-1 | `client-pair-ends-session` | `apps/ClientAppleTests/FirstPracticeTests+OpenSession.swift` |
| FIRST-WORDS-1 | `client-setup-plain-words`, `client-setup-plain-texts`, `client-typed-words`, `client-mac-button-name` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-WORDS-1 | `client-pair-answer`, `client-pair-reason-shows` | `apps/ClientAppleTests/PairingSheetTests.swift` |
| FIRST-DIGITS-1 | `client-code-only-when-asked` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-DIGITS-1 | `pairing-ticket-asks` | `Tests/NetworkAdaptersTests/PairingCodeLifeTests.swift` |
| FIRST-DIGITS-1 | `host-pair-hand` | `apps/HostMacTests/HostAnswerByHandTests.swift` |
| FIRST-DIGITS-1 | `client-pair-paste` | `apps/ClientAppleTests/FirstMacPageTests.swift` |
| FIRST-DIGITS-1 | `client-pair-paste-waits` | `apps/ClientAppleTests/PairingSheetTests.swift` |
| FIRST-TRUST-1 | `client-nearby-macs`, `client-pair-address`, `client-pair-address-sheet` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-PERMIT-1 | `host-pair-permission`, `host-pair-permission-ask`, `host-pair-return`, `host-pair-quit` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |
| FIRST-LINK-1 | `host-pairing-link`, `host-pairing-link-end`, `host-pairing-link-late`, `host-pair-reach` | `apps/HostMacTests/HostSetupPartsTests.swift` |
| FIRST-CODE-1 | `host-pair-no-new-code`, `host-pair-status`, `host-pair-late-success` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |
| FIRST-RETRY-1 | `client-pair-scan-again`, `client-pair-dead-code` | `apps/ClientAppleTests/FirstRunPairingTests.swift` |
| FIRST-RETRY-1 | `client-pair-waiting-camera`, `client-pair-signed-in`, `client-pair-network-tailscale` | `apps/ClientAppleTests/PairingSheetTests.swift` |
| FIRST-RETRY-1 | `pairing-events` | `Tests/NetworkAdaptersTests/PairingTicketInvalidationTests.swift` |
| FIRST-RETRY-1 | `host-pair-refused-code`, `host-pair-used-code` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |
| FIRST-RETRY-1 | `host-pair-hides-used` | `apps/HostMacTests/HostPairingApprovalTests.swift` |
| FIRST-BUSY-1 | `host-pair-busy-line`, `host-pair-no-code-in-session`, `host-pair-session-ends-code` | `apps/HostMacTests/HostPairDeviceSheetTests.swift` |
| FIRST-BUSY-1 | `host-pair-end-session` | `apps/HostMacTests/HostSessionEndTests.swift` |

## Walk with a new person

| Step | Action | Expected |
|---|---|---|
| 1 | Use a Mac with no permission for Vetro and a phone with no Vetro. Install both apps. | The setup of the Mac starts with the screen. |
| 2 | Click Allow Screen Recording. Switch on Vetro for Mac, and select Quit & Reopen. Then allow control and click Show the Code. | After the restart, the setup comes back on the screen step, takes one tiny picture and goes on to the second step. At the end it shows a code. |
| 3 | Tap Scan the Code, allow what iOS asks for and scan the code. A second person counts taps and questions. | iOS asks 2 questions: first the camera, then Local Network. With an open plan or a self-build: 3 taps or fewer with the 2 answers, 0 other questions, and the live picture shows. With no plan, the payment page opens. |
| 4 | Look at the Mac. Type a word on the phone. Click Next and Done. | The setup names the phone and shows the practice field. After Done, the window closes. |
| 5 | Open Pair Device from the menu bar. | The sheet names the first phone and shows no code. |
| 6 | Click End Session. Scan the new code with a second phone. | The first phone says that another device controls the Mac. The second phone opens its Session. |
| 7 | Scan the code with the Camera app of a third phone. | Vetro opens its scanner. |
| 8 | On the first phone, open the scanner again. | iOS asks 0 questions, and the camera picture shows. |

## Formal model

`formal/FirstRun.tla` has the sheet, the camera, the typed details, the pairing, its failure, the lock, the Session and the code on the Mac. TLC finds 157 states and no error. An unlock that sends the typed details, goes on with a pairing or opens the camera breaks `AReturnedSheetOnlyHoldsText`.
