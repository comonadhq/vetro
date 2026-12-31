---
plan: first-day-journey
tier: standard
status: active
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: [S1, S3]
reviewed: 2026-12-31
terms: [Host, Client, Pairing, Session, Sharing, Transport Route, Tailnet Node, Remote Setup, Vetro Display, Approval, Agent Request, Ask Step, Vetro Plan]
---

# A new person controls their Mac on the first day with no dead end, and Vetro looks like its website

On 31 December 2026, a review read the Client and the Host screen by screen, with 197 new pictures.
It gave 110 findings. A second check confirmed 84, corrected 26 and refuted 0. Thirteen sessions hold them, from the first launch to the daily use. All of them ship together in v1.0.
The owner asked for a blur in place of the logo page, and for a privacy level that is low at first.
The owner also asked for a clear explanation of Wi-Fi and Tailscale.

## Context

- App Lock locks at each inactive moment, also for Control Center. It closes each page, shows a logo page and waits for a tap (`apps/ClientApple/Security/FaceIDLockController.swift`).
- After a purchase, the payment page closes and no Mac opens (`apps/ClientApple/State/WorkspaceStore+Payment.swift`).
- Away from home, a Mac with only a local address says "No answer. It possibly sleeps.", also when the Mac is awake (`apps/ClientApple/State/MacState.swift`).
- The Mac setup starts with 2 switches. Screen Recording and Accessibility come later, above the QR code (`apps/HostMac/UI/Settings/HostSetupView.swift`).
- No screen of the Client explains Wi-Fi and Tailscale. The Host has one line below the QR code.
- The apps use canvas `#F2F3F7`. `docs/brand.md` and the website use `#F4F3EF`.
- A test on real screens shrank each picture to a few color cells and made it large again. At 24 cells, normal screens are not readable, but text at 8 times zoom is. At 8 cells, a person reads nothing.
- Text recognition found 0 words at 12 cells, and a person still read "PIN 482". So a cell limit is the rule, and text recognition is only a second check.
- Vetro holds the Mac awake only during a Session. So a Mac that sleeps does not answer through Tailscale, and no text says it.
- The full review with each text and each file is in the shared Git directory, `astack/plans/first-day-journey/review/`.

## Goal

Goal. A new person installs both apps, pairs, pays and controls the Mac with no dead end, and knows how to reach it away from home.
Decision. Is the first day good enough to put Vetro in front of people who never saw it?
Done when. 3 of 3 new people reach the live picture with no help, and each names the two ways to reach the Mac (0 people today).

## Scope

- In. App Lock, the privacy cover, Face ID, the first run of the Client and the Host, the payment page and the `/mac` page.
- In. Wi-Fi and Tailscale in plain words on both apps, and the first time away from home.
- In. One palette, one set of shared parts, and the state, error, Session, Settings and Ask screens.
- In. Voice on both apps, an iPhone as the microphone of the Mac, and the check for App Review.
- Out. A change of price, of the trial or of what the Vetro Plan holds (ADR 0014).
- Out. A weaker rule of ADR 0001, 0013, 0017, 0020 or 0023.
- Out. The two models Pointer and Touch, the V button and the place of the trackpad, which the owner approved.
- Out. A new transport, a relay, and a Tailscale credential in the QR code (ADR 0008 D2).

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Vetro blurs the present screen in place of a page with the logo | Keep the logo page | two-way | user R1 | plan |
| D2 | goal | One Privacy setting has three levels. Relaxed is the default, with a soft blur and no App Lock. Private adds App Lock and a strong blur. Strict shows a plain page and asks before each action. Customize keeps each single choice | Three separate controls and a status line | two-way | user R3 | plan |
| D3 | goal | The first run explains Wi-Fi and Tailscale on both apps, and again at the first time away | One line below the QR code | two-way | user R2 | plan |
| D4 | rule | The cover is a still of at most 24 cells for Relaxed and 8 for Private. Zoom makes it stronger, down to 8 cells from 3 times zoom. Strict shows a plain page | A live system blur, which leaves large text readable in the app switcher | two-way | evidence | `review/frost.md` in the shared Git directory |
| D5 | rule | An inactive moment hides the screen and does not lock. The background locks, as today | A lock for each call or Control Center | two-way | user R4 | plan |
| D6 | rule | Face ID starts by itself, at most one time for each lock. A button shows only after a miss | A tap before each Face ID | two-way | user R4 | plan |
| D7 | rule | An update never lowers a saved choice, and a lower level needs a fresh Face ID | Move all present users to Relaxed | two-way | user R4 | plan |
| D8 | rule | The picture stays sharp while Face ID checks one Mac action, because the person must see what they approve (ADR 0023) | Blur the request too | two-way | evidence | docs/adr/0023-a-password-prompt-of-macos.md |
| D9 | rule | The Host setup is one window with one request at a time. Facts select the page, and Vetro saves no page number | A switch page, then a code with a warning above it | two-way | user R4 | plan |
| D10 | rule | The ways have the names Wi-Fi, Tailscale and Cloudflare, in this order, with one symbol and one small drawing on all surfaces | Five names for the local network | two-way | user R4 | plan |
| D11 | rule | Cloudflare stays out of the first run | Three ways at the first step | two-way | user R4 | plan |
| D12 | tech | One palette file in `apps/Shared` holds the values of `docs/brand.md` for both apps | Two palettes that a person keeps equal | two-way | user R4 | plan |
| D13 | | Superseded by D20 | | | | |
| D14 | rule | The Mac app has the file name `Vetro for Mac.app` before v1.0 | A rename after v1.0 | two-way | user R4 | plan |
| D15 | | Superseded by D21 | | | | |
| D16 | rule | The sign-in button says "Sign In to Tailscale", as plain text with no logo | Keep "Sign in to your tailnet" | two-way | user R4 | plan |
| D17 | rule | Relaxed and Private ask for Face ID one time for each visit, as today. The website and the Host then say so | A fresh Face ID for each Agent Request, which only Strict gives | two-way | user R3 | plan |
| D18 | rule | The Host offers one time to stay awake while it has power, and the page about the two ways says that a sleeping Mac does not answer | A promise of "from anywhere" with no word about sleep | two-way | user R4 | plan |
| D19 | rule | One drawing, one success moment and one layout of Remote Access. `review/settled.md` in the shared Git directory names the choice for each conflict | Build each proposal as its reviewer wrote it | two-way | evidence | `review/settled.md` in the shared Git directory |
| D20 | goal | All sessions ship together in v1.0 | Some sessions in later updates | two-way | user R5 | plan |
| D21 | rule | Vetro keeps its screen access inside what Apple allows each app. It asks for no special entitlement and brings each question of macOS while the person is at the Mac | A request to Apple for Persistent Content Capture | two-way | user R4 | plan |
| D22 | goal | Voice is easy on the Client and on the Host, with the same words, the same look and one way to stop | Two voice functions with their own names | two-way | user R4 | plan |
| D23 | goal | An iPhone is a microphone for the Mac | Wait for the first update after v1.0 (ADR 0029 D1) | two-way | user R4 | plan |
| D24 | goal | The Client passes App Review, also when the reviewer has no Mac | Send it and wait for the answer | two-way | user R4 | plan |

## Domain and effects

```domain
context Client
agg  AppLock @ apps/ClientApple/Security/FaceIDLockController.swift: FaceIDLockController
agg  PrivacyChoice @ apps/ClientApple/Security/PrivacyChoice.swift: PrivacyChoice
inv  FD1 AppLock: an inactive moment hides the screen and keeps the lock open, and the background locks
inv  FD2 AppLock: one lock starts at most one automatic Face ID prompt
inv  FD3 PrivacyChoice: a cover has 24 cells or fewer on its short side, and 8 or fewer from 3 times zoom
inv  FD4 PrivacyChoice: no update and no level change lowers a saved choice without a fresh match
step frostCells : (CoverStrength, number) -> number
step levelOf : PrivacyChoice -> PrivacyLevel
law  L1 FD1 each scene order gives a cover before a snapshot and a lock only in the background  check: tla ClientAppLock.AwayIsCoveredUnlessAPromptIsOpen
law  L2 FD2 no order of misses, calls and returns starts a second automatic prompt for one lock  check: tla ClientAppLock.AtMostOneAutomaticPromptForEachLock
law  L3 FD3 each strength and each zoom from 1 to 8 gives a count inside the limit  check: prop privacy-frost-cells
law  L4 FD4 each saved choice of version 1.0 keeps or raises its protection after the update  check: prop privacy-choice-never-lowers
rung R4
```

## Sessions

### S1 Vetro blurs the screen, and an interruption costs no Face ID and no open page

State. now
Lane. a
Depends on. None.
Exit.
- Given App Lock on, when Control Center is open for less than 60 seconds, then 0 Face ID prompts show. The open page stays.
- Given the background, then App Lock locks at once and the app switcher shows only the blur.
- Given zoom 8, then the cover has 8 cells or fewer on its short side.
- Given the payment sheet, the camera question or the alert question of Vetro, then its page stays open and sharp.
Proof. `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3' -parallel-testing-enabled NO -only-testing:VetroClientTests/FaceIDLockTests -only-testing:VetroClientTests/AppSwitcherCoverTests`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Correct the lock models to the present code, then add the cover and the one prompt | W1 | a | `formal/ClientAppLock.tla`, `formal/FirstScreenMacs.tla`, `formal/OSSurfaceLaunchSafety.tla`, `formal/VideoSinkRecovery.tla` | D5, D6 | Each model passes, and a model with the old inactive lock fails the new invariant | `tlc -config formal/ClientAppLock.cfg formal/ClientAppLock.tla` | report |
| 2 | Add the pure privacy types and the cell count | W1 | b | `apps/ClientApple/Security/PrivacyChoice.swift#levelOf`, `apps/ClientApple/Security/PrivacyFrost.swift#frostCells` | D2, D4, D7 | A table test covers each strength with zoom 1 to 8, and each saved choice of today | `swiftformat --lint apps/ClientApple/Security` | report |
| 3 | Draw the cover from the cells and remove the logo | W2 | a | `apps/ClientApple/Security/WindowPrivacyCoverCoordinator.swift`, `apps/ClientApple/Video/AVSampleBufferDisplaySink.swift` | D1, D4 | The cover depends only on the cell averages, and pictures show each level in light and dark | `scripts/export-screens.sh client privacy-lock` | approve ui |
| 4 | Lock only in the background or after 60 seconds, and name each question of Vetro | W3 | integrator | `apps/ClientApple/Security/FaceIDLockController.swift`, `apps/ClientApple/State/WorkspaceStore+Lifecycle.swift` | D5, D8 | The list of 15 questions in the review has one test row each | `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3' -parallel-testing-enabled NO -only-testing:VetroClientTests/FaceIDLockTests` | report |
| 5 | Write the decision record, amend ADR 0023, and correct `MACS-4` and the audit note | W4 | integrator | `docs/adr/0034-a-privacy-level-decides-what-vetro-hides.md`, `docs/brand.md`, `docs/reference/b20-s10-first-screen-macs-contract.md`, `docs/reference/b06-s6-release-security-audit.md` | D1, D2, D5 | No text says that the cover shows the mark or that an inactive moment locks. `MACS-4` allows colors and 0 readable names | `astack check adr --base main` | report |

### S2 Face ID starts by itself, and one Privacy setting has three levels

State. next
Depends on. S1.
Exit.
- Given a locked Vetro, when a person opens it, then Face ID starts with 0 taps.
- Given a match, then the blur stays until the first new picture, for 900 ms at most, and no black page shows.
- Given Settings, then Privacy shows Relaxed, Private and Strict, and a lower level asks for Face ID.
- Given App Lock on before the update, then Privacy shows Private and nothing gets weaker.
- Given Face ID off for Vetro, then one button opens the Settings app.
Proof. `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3' -parallel-testing-enabled NO`

### S3 The two apps and the website use one palette, one set of steps and one drawing of the way to the Mac

State. now
Lane. c
Depends on. None.
Exit.
- Given both apps, then each value of the palette is equal to `docs/brand.md`, and 1 file holds them.
- Given each text on each surface, then the contrast is 4.5 or more in light and dark.
- Given a search for `accentColor` in the Client, then it gives 0 results.
- Given Wi-Fi, Tailscale and Cloudflare, then 1 shared type gives the name, the line and the symbol on both apps.
Proof. `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3' -parallel-testing-enabled NO -only-testing:VetroClientTests/ClientKitTokensTests`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Put one palette in the shared code and delete the two old ones | W1 | c | `apps/Shared/KitPalette.swift`, `apps/Shared/KitColor.swift`, `apps/ClientApple/UI/Kit/`, `apps/HostMac/UI/Kit/` | D12 | The contrast tests of both apps pass with the new values | `swiftformat --lint apps/Shared` | report |
| 2 | Add the numbered step, the plate, the prism edge, the success moment and the motion scale | W2 | c | `apps/Shared/Kit/`, `apps/Shared/Optics/` | D10, D12 | Each part has a light and a dark picture, and a still form for Reduce Motion | `swiftlint lint --strict apps/Shared` | report |
| 3 | Add the shared names of the ways and the drawing | W2 | d | `apps/Shared/MacWay.swift`, `CONTEXT.md` | D10 | A table test holds the names, the order and the symbols | `astack check ste CONTEXT.md --surface doc --mode deny` | report |

### S4 A new person goes from the first launch to the live picture on the phone with no dead end

State. later
Depends on. S2, S3.
Fog. The findings are `PF-2`, `PF-6` to `PF-8`, `PF-10` to `PF-13`, `PF-15`, `MF-13`, `UT-15` and `VI-5`. The purchase opens the Mac. iOS asks for Local Network after the first tap of the person, below one line that explains it. The page after the scan says first that the Pairing worked. This needs a real iPhone, because the simulator does not ask.

### S5 The Mac setup asks for one thing at a time and survives the restart of macOS

State. later
Depends on. S3.
Fog. The findings are `MF-1` to `MF-9`, `MF-11`, `MF-12`, `MF-14` and `MF-15`. 12 questions need a try on a real Mac first. They are `T1` to `T12` in the review, for example the order of the Override pages. ADR 0016 gets an amendment, because the two first switches go away. macOS shows its words in the language of the person, so a drawing carries each step.

### S6 Each person knows Wi-Fi at home and Tailscale away, and the first time away has a way forward

State. later
Depends on. S4, S5.
Fog. The findings are `PF-1`, `PF-3` to `PF-5`, `PF-9`, `MF-10`, `RE-1`, `RE-9` to `RE-14` and `UT-13`. The offer comes after the first success on both apps. The Mac approves the phone, so nobody types a password on the phone. Away, the Client first tries the Mac, then says "Away from its Wi-Fi" and offers a reminder. A hotspot or a VPN can still reach a local address, so Vetro never blocks the try.

### S7 Each state of a Mac has one line and one button, and a short network drop keeps the place

State. later
Depends on. S6.
Fog. The findings are `RE-2` to `RE-5`, `RE-8`, `RE-15` and `RE-16`. During a reconnect, the last picture stays under the same blur. Wake from the phone waits for the Apple grant of `#103`.

### S8 The open Session is large enough to read, and each blocked state says what to do

State. later
Depends on. S7.
Fog. The findings are `SE-1` to `SE-16`, `TR-6`, `TR-11` and `TR-14`. The button Fit to iPhone turns the Vetro Display on with the front window. The Vetro Display on a real Mac needs one walk first. The top of the trackpad gets one owner before any part moves there. The gallery has no picture of the password bar, so it needs one.

### S9 Settings, Ask and alerts say one thing in one place

State. later
Depends on. S2, S3.
Fog. The findings are `UT-1`, `UT-2`, `UT-4` to `UT-10`, `UT-12`, `UT-14`, `UT-16`, `PF-14`, `TR-10`, `VI-4`, `VI-6`, `VI-9`, `VI-13` and `VI-14`. Ask gets its own pane on the Host. The website, the Client and the Host must agree about alerts for a closed app.

### S11 Voice is one button on both apps, and a person sees what Vetro understood

State. later
Depends on. S3.
Fog. A check of the present voice paths on both apps runs now. The known defect is `TR-14`. After the question of iOS, the first tap on the microphone does nothing. Nobody tried a real voice in a room, so `S10` has this test.

### S12 A person talks into the iPhone, and the Mac hears it

State. later
Depends on. S11.
Fog. There are two uses. Vetro on the Mac can hear the phone with no installed part. Other Mac apps hear it only through an audio plug-in, which ADR 0029 puts after v1.0. The question, the encryption and the indicators are in the code and off. A check of the installation with one approval and no new certificate runs now.

### S13 The Client passes App Review, also with no Mac at the reviewer

State. later
Depends on. S4, S11.
Fog. A check of each guideline runs now. The reviewer needs a way to see the app with no Mac, for example a built-in sample Mac and a video. The usage texts must name each real use, such as the voice for the Mac.

### S10 New people walk the first day on real devices, and the website shows the present app

State. later
Depends on. S6, S7, S8, S9, S11, S12, S13.
Fog. The finding is `VI-15`. The guides of the website still name old menus, so they change too. One person uses a clean Mac and a phone with no Vetro while a second person counts taps, reads and questions. The pictures of the website and the store come after the palette, one time.

## How each step runs

- `S1` holds `TR-1`, `TR-2`, `TR-5` and `TR-13`. `S2` holds `TR-3`, `TR-4`, `TR-7` to `TR-9`, `TR-12`, `TR-15`, `TR-16`, `UT-3`, `UT-11` and `VI-12`.
- One builder and one simulator at a time, with 4 jobs at low priority. Copy the lock scripts of `.build/tools` first. A new simulator needs 2 minutes of first work, so lower its priority with `renice` and use it again.
- Each `approve ui` checkpoint shows the present picture beside the new one, in light and dark, for iPhone and iPad.
- Each changed text gets its 9 languages in the same session. The Host stays in English.
- Read the findings of the session in the shared `review/` directory first. A corrected finding uses the words of its verdict.

## Proof

- Each session passes the commands of `AGENTS.md` and the interface tests on an iPad.
- `PrivacySnapshotUITests` proves that the app switcher shows 0 words of the Mac for each level.
- The walk of `S10` gives the numbers of the goal.

## Premises

- P1. A window drawing on iOS 27 includes the video picture, or `displayedPixelBuffer()` gives it. Falsifier. The cover of a Session on a real iPhone has a black picture area in `S1`.
- P2. The cells of one screen are ready in 16 ms on the oldest iPhone with iOS 27. Falsifier. A measurement in `S1` is above 16 ms, and the cover then uses the plain page.
- P3. One explanation after the first success is sufficient for Wi-Fi and Tailscale. Falsifier. 1 of 3 new people in `S10` cannot name the two ways.

## Risks

- The soft blur of Relaxed shows the colors and the layout of the Mac in the app switcher, where nothing shows today. Private and Strict show less.
- An own question of Vetro that never ends keeps a page sharp in the app switcher. The mark ends with the call and at each return, and the page list holds no Mac picture.
- An automatic Face ID prompt can loop, as before `#326`. The model and one test hold the limit of one prompt for each lock.
- The palette makes each picture of the website and the store old. `S10` takes them one time.

## Unresolved questions

None.
