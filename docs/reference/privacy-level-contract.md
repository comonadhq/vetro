# Privacy Level Contract

This document gives what Vetro hides on the iPhone and iPad, when it locks and when it asks for Face ID or Touch ID. ADR 0034 holds the reasons.

## Use it

Settings, Privacy has three levels. A new person starts with Relaxed.

| Level | When Vetro is hidden | To open Vetro | Before Vetro acts on the Mac |
|---|---|---|---|
| Relaxed | Soft blur | No check | One check for each visit |
| Private | Strong blur | Face ID or Touch ID | One check for each visit, and the one to open Vetro counts |
| Strict | Plain page | Face ID or Touch ID | A check for each approval, password and unlock, also for a button in a followed window |

Customize shows each single choice. A mix that fits no level has the name Custom. With the check Never, one tap approves a request, fills the password of the Mac and unlocks the Mac. The line below this choice names all three. With Once per Visit, a match that opens Vetro counts as the check, and the passcode does not count. The line below that choice says so.

A higher level needs no check until App Lock goes on. A lower level always needs one. When the check fails or the person cancels it, nothing changes.

A choice that asks less before actions on the Mac also needs a face or finger that each paired Mac knows (`WorkspaceStore.setPrivacy(_:)`). One choice is for all Macs. After a new face or finger, the person confirms on the Mac first. The page says this, has the button Confirm on Mac while that Mac is open, and changes nothing before it. After an update of iOS, the same face or finger passes.

## Cover

- `frostCells(_:zoom:)` gives the number of color cells on the short side of the screen (`apps/ClientApple/Security/PrivacyFrost.swift`). Soft blur has 24 cells at zoom 1, and 8 from 3 times zoom. Strong blur has 8 at each zoom.
- `PrivacyFrostSampler` draws the window small, averages it to the cells and overwrites the small drawing. The cover holds only the cells.
- The picture of the Mac has a separate layer. When the window drawing has a black place there, the sampler takes the frame that shows.
- When the drawing fails, the cover is the plain page.
- A locked Vetro uses its first cover again, so the blur does not get paler with each check.
- The cover stays above each page that opens later in the same window.
- The sample Mac gets the same cover as a real Mac, also with no paired Mac and with App Lock off.
- With Reduce Transparency or Increase Contrast, the cover is the plain page. When one of them goes on later, an open cover, the lock page and a held page get plain at once.

## Lock

- An inactive moment, for example Control Center, a call or the app switcher, installs the cover. The open page stays, and nothing locks. The sound of the Mac goes on.
- The background locks at once. An inactive moment of 60 seconds or more locks on the return.
- The clock runs on while the device sleeps.
- A lock hides each page and the picture of the Mac, stops a connection that starts and ends each open check. A lock on the return closes the pages with no animation before the cover goes.
- After the unlock, some pages open again: Settings, Gestures and Mac Details at their place, Enter Details with its values, and the Tailscale sheet. `LeftPages` holds the place in memory only (`apps/ClientApple/State/WorkspacePage.swift`).
- The page Use This Mac from Anywhere returns at its sign-in when the person was there.
- The scanner and the page Use as Microphone do not open again, so no camera and no microphone starts by itself. A pairing that ran at the lock ends, and only a tap starts a new one.
- Cloudflare Sign-In keeps the Client ID and not the Secret. An edited Client ID stays also when a Service Token is saved, and the Secret is then empty. The Tailscale sheet and that page start a new sign-in, because no node runs in the background.
- A page that the person closed, and a page that a widget or a link closed, does not open again. Each other page stays closed after a lock, but Send Photos and Free Up Space open again too.
- A match that comes while Vetro is not active is valid for 60 seconds.
- After the match, the blur stays until the first new picture, for 900 ms at most.

## A lost connection

- When a Session loses its connection, `WorkspaceStore.holdPlace(of:reconnects:)` draws the last screen with the same number of cells as the cover (`apps/ClientApple/State/HeldPlace.swift`). It does this before Vetro deletes the last frame of the Mac. Only the cells stay.
- Strict, Reduce Transparency and Increase Contrast give the plain page.
- The held page takes no input, sends nothing to the Mac and shows no approval.
- The background deletes the held picture. App Lock, each end of the tries and Show My Macs delete the picture and the place.
- A drop behind App Lock holds nothing.
- After the new connection, the blur stays until the first picture or a question of the Mac, and for 2 seconds at most.

## Questions of Vetro

During these questions, an inactive moment shows no cover and does not count for the 60 seconds:

- the payment sheet of the App Store
- the camera question on Pair Mac
- the question about notifications
- the question about the microphone
- the question about the local network
- the check of a new Privacy setting
- each check of one Mac action, as in ADR 0023

The iPhone keyboard in a password field of the Mac also keeps the page sharp, because AutoFill makes Vetro inactive (ADR 0023). The 60 seconds count there.

iOS does not say when the question about the local network ends. So this question ends at the first return to Vetro after it, also when the line about it still shows (`NearbySearch`).

A question that ends while Vetro is not active gets the cover in 1 second, and the 60 seconds start. A match for a new Privacy setting is valid for 1 second in that case. The background covers and locks in each case.

## Check that starts by itself

- One lock starts one check with no tap. After an interruption by iOS, it starts one more time.
- After no match or a cancel, a small card shows with one button. The button opens the Settings app when Face ID is off for Vetro.
- On Private, the card also has Use Passcode. It takes the passcode of the device. In Customize, a choice with the check Every Time or Never does not have it.
- The check that starts by itself never takes the passcode, also when the device has no saved face or finger. With Strict, Vetro then opens only after the person adds a face or a finger in the Settings app.
- The passcode opens Vetro and gives no trust for an action on the Mac. The first action after it starts a check.

## Acceptance criteria

- Given a new person, then the level is Relaxed. Given a choice of an earlier version, then the update keeps or raises it [criterion:PRIV-LEVEL-1].
- Given a lower level or App Lock that goes on, then a fresh check comes first. A failed check changes nothing. Given a face or finger that no Pairing knows, then the checks before actions on the Mac stay [criterion:PRIV-LEVEL-2].
- Given each cover strength and each zoom, then the cover has no more cells than the limit. It holds only their averages [criterion:PRIV-COVER-1].
- Given a match, then the blur stays until the first new picture, and for 900 ms at most [criterion:PRIV-COVER-2].
- Given an interruption of less than 60 seconds, then nothing locks. Given 60 seconds or the background, then Vetro locks [criterion:PRIV-LOCK-1].
- Given a question that Vetro asked, then its page stays sharp until the question ends [criterion:PRIV-LOCK-2].
- Given one lock, then at most one check starts by itself, and one more after an interruption by iOS [criterion:PRIV-LOCK-3].
- Given a missed check on Private, then the passcode of the device opens Vetro, and the next action on the Mac still needs a match. Given Strict, or a choice with the check Never, then no passcode opens it, also with no saved face or finger [criterion:PRIV-LOCK-4].
- Given an open page at a lock, then no part of it shows behind the lock. After the unlock, the page is there again with its place and its typed text. It pairs nothing and keeps no Secret [criterion:PRIV-LOCK-5].
- Given a lost connection, then the last screen stays only as the cells of the level. The background, App Lock, a new level and each end delete it [criterion:PRIV-HELD-1].
- Given a search for App Lock, then Customize opens and stays open. The line below each choice of the check says what this choice permits [criterion:PRIV-PAGE-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| PRIV-LEVEL-1 | `privacy-default`, `privacy-levels`, `privacy-choice-never-lowers`, `privacy-cover-saved` | `apps/ClientAppleTests/PrivacyChoiceTests.swift`, `apps/ClientAppleTests/PrivacyCoverTests.swift` |
| PRIV-LEVEL-2 | `privacy-lower-asks`, `privacy-lower-mixed`, `privacy-change-asks`, `privacy-change-old-match`, `privacy-change-order` | `apps/ClientAppleTests/PrivacyChoiceTests.swift`, `apps/ClientAppleTests/AppLockInterruptionTests.swift` |
| PRIV-LEVEL-2 | `privacy-lower-known-person`, `privacy-lower-each-mac`, `privacy-lower-after-update`, `privacy-lower-cover` | `apps/ClientAppleTests/PrivacyKnownPersonTests.swift` |
| PRIV-COVER-1 | `privacy-frost-cells`, `privacy-frost-odd-zoom`, `privacy-frost-averages`, `privacy-frost-place`, `privacy-frost-sizes`, `privacy-frost-smooth`, `privacy-cover-cells`, `privacy-cover-plain`, `privacy-cover-turns-plain`, `privacy-cover-above`, `privacy-cover-kept`, `privacy-cover-reused` | `apps/ClientAppleTests/PrivacyFrostTests.swift`, `apps/ClientAppleTests/PrivacyCoverTests.swift` |
| PRIV-COVER-2 | `privacy-cover-waits` | `apps/ClientAppleTests/PrivacyCoverTests.swift` |
| PRIV-LOCK-1 | `applock-interruption`, `applock-interruptions-apart`, `applock-background`, `applock-background-question`, `applock-visit-end`, `applock-absence-after-question`, `applock-late-match` | `apps/ClientAppleTests/AppLockInterruptionTests.swift` |
| PRIV-LOCK-2 | `applock-own-question`, `applock-own-question-end`, `applock-payment-question`, `applock-network-answered`, `applock-silent-alerts` | `apps/ClientAppleTests/AppLockInterruptionTests.swift` |
| PRIV-LOCK-3 | `applock-automatic`, `applock-automatic-again` | `apps/ClientAppleTests/AppLockInterruptionTests.swift` |
| PRIV-LOCK-4 | `applock-passcode-no-trust`, `applock-passcode-away`, `applock-passcode-strict`, `applock-passcode-no-face`, `privacy-passcode-choice` | `apps/ClientAppleTests/PrivacyPasscodeTests.swift` |
| PRIV-LOCK-5 | `lock-page-returns` | `apps/ClientAppleTests/OpeningPageTests.swift` |
| PRIV-LOCK-5 | `client-pair-lock-typed`, `client-pair-draft-ends`, `tailnet-lock-returns`, `away-lock-returns` | `apps/ClientAppleTests/PagesOverLockTests.swift` |
| PRIV-LOCK-5 | `cloudflare-lock-keeps-id`, `cloudflare-lock-keeps-edit` | `apps/ClientAppleTests/ClientCloudflareSettingsTests.swift` |
| PRIV-HELD-1 | `held-picture-cells`, `held-picture-plain`, `held-picture-background`, `held-place-locked`, `held-arrival` | `apps/ClientAppleTests/HeldMacTests.swift` |
| PRIV-HELD-1 | `held-picture-level` | `apps/ClientAppleTests/ReturnToTheMacTests.swift` |
| PRIV-HELD-1 | `held-picture-turns-plain` | `apps/ClientAppleTests/PrivacyCoverTests.swift` |
| PRIV-PAGE-1 | `privacy-customize-open` | `apps/ClientAppleTests/PrivacyCoverTests.swift` |
| PRIV-PAGE-1 | `privacy-never-words`, `privacy-visit-words` | `apps/ClientAppleTests/PrivacyChoiceTests.swift` |

## Formal model

`formal/ClientAppLock.tla` holds the cover, the lock, the 60 seconds, the questions of Vetro and the check that starts by itself. `docs/reference/b18-s4-biometric-unlock-contract.md` names its older rules.

## Limits

- Nobody tried the return of a page above the blur on a real iPhone yet.
- The code of a new device stays in memory while Vetro is locked. It works one time and for approximately 2 minutes.
- When iOS shows no question about the local network, one interruption in the first 2 seconds after the tap counts as that question.
- Nobody tried Use Passcode on a real device yet. The simulator has no passcode.
- Nobody measured the time to draw the cover on the oldest iPhone with iOS 27 yet. The held picture has the same limit.
- When a drop comes a long time after the return from the background, the last frame can be gone. The blur then has a dark area in place of the Mac. Nobody tried this on a real iPhone yet.
- With Relaxed, a person who looks at the app switcher sees the colors of the last screen.
- The interface test of the app switcher uses a test page. It has the soft blur of Relaxed with App Lock off, and the strong blur of Private with App Lock on. No automated test looks there on Strict, or with a picture in the video layer of the Mac. Step C3 of `docs/reference/first-day-device-walk.md` does this by hand.
