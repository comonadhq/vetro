# The first day on real devices

This list has each step of the plan `docs/plans/first-day-journey.md` that no simulator can prove. One person does it before the release. It needs an iPhone, an iPad, a Mac and about 2 hours.

Write the date, the versions and the result beside each step. A step that fails stops the release only when its row says so.

## Before you start

- Use the release build of both apps, not a debug build.
- For part A, use a Mac user account that never had Vetro. For part B, delete Vetro from the iPhone first.
- A second person counts each tap, each question of the system and each text that the first person must read.

## A. The Mac, from the download to the code

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| A1 | Open the disk image and start Vetro from it. | Vetro offers to move itself into Applications and starts again from there. | yes |
| A2 | Click the button for the screen and allow it in System Settings. | The setup continues by itself. When macOS wants a restart of the app, Vetro says so. | yes |
| A3 | Click the button for the control and allow it. | The setup continues in 2 seconds, with no other click. | yes |
| A4 | Click Refuse in the question for the local network. | The code still shows, and one line says how to repair it. | no |
| A5 | Update an installed release candidate with its own update. | The new app has the name Vetro for Mac, keeps each Pairing and opens at login. | yes |
| A6 | Do the same with the package manager. | The old app is gone and the new one runs. | yes |

## B. The iPhone, from the store to the first click

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| B1 | Open Vetro and tap Scan the Code. | iOS asks for the camera and for the local network. No question comes before a tap. | yes |
| B2 | Scan the code. | The Mac is paired in 10 seconds. | yes |
| B3 | Refuse the camera, and use the link of the Mac. | The page accepts the link that the Mac copied. | no |
| B4 | Buy in the sandbox. | The Mac opens directly after the payment. | yes |
| B5 | Leave the Wi-Fi and open Vetro. | The first screen offers the way from outside one time and explains it. | no |
| B6 | Sign in to Tailscale on both devices. | The Mac opens from the mobile network. | yes |
| B7 | Try the personal hotspot, a VPN and a network with only IPv6. | The Mac opens, or one line names the cause. | no |

## C. Face ID and privacy

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| C1 | Choose Private and leave Vetro during a Session. Return. | The picture is blurred, Face ID starts by itself and the picture is sharp again. | yes |
| C2 | Cover the camera and choose Use Passcode. | The passcode of the iPhone opens Vetro on Private. On Strict it does not. | yes |
| C3 | Open a Session with a page of text on the Mac. Look at the app switcher on each level. | No level shows a word of the Mac. Relaxed and Private show only blurred colors, and Strict shows a plain page. | yes |
| C4 | Add a face to the iPhone. Then unlock the Mac from the phone. | The phone names the change. It asks for a confirmation on the Mac and not for a new Pairing. | yes |
| C5 | Confirm in the window on the Mac. | Unlock, password and approval work again. | yes |

## D. Voice

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| D1 | On the iPhone, tap the microphone and speak into a text field of the Mac. | The words arrive. A stop loses no word. | yes |
| D2 | Hold the microphone, speak and let go. | The words arrive when the finger lifts. | no |
| D3 | Do D1 with AirPods. Then take a phone call in the middle. | Dictation ends with one sentence and keeps the words. | no |
| D4 | On the Mac, click Turn On and Talk, then Allow. | The Mac listens by itself. | yes |
| D5 | Say "Open Notes" and press Return. Then say "put it on the left" and click Undo. | Each step does what the card says. | yes |
| D6 | Say a sentence and click the microphone at once. | The sentence still arrives. | no |
| D7 | While the Mac listens, open Terminal and go back. | The card says that it is ready, with the button Talk. | yes |
| D8 | Lock the Mac while it listens. | The orange dot of macOS goes away. | yes |
| D9 | Mute the microphone. | After 15 seconds the card names it. | no |
| D10 | Choose the locked iPhone as the microphone. Then unlock it. | The card says what to do. | no |
| D11 | Turn on Control-Shift-Space and use it in a code editor. | Ask opens, and the editor does nothing. | no |
| D12 | Do D5 with loudspeakers, with headphones and with VoiceOver. | Vetro does not hear its own voice. | no |
| D13 | Three people say 20 requests each in a normal room. | Write the number of requests that Vetro understood. | no |

## E. Alerts

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| E1 | Turn on alerts on the phone only, close Vetro and send a test request. | The Mac says that no phone is connected. The page on the phone names the step on the Mac. | no |
| E2 | Turn on both switches and send it again. | The alert arrives with no name of the Mac. A tap opens the request. | yes |
| E3 | Answer the request of E2, end the Session and close Vetro. Send a new request and do nothing for 1 minute. | The Mac says "No phone connected in 1 minute." and names two things to check. Nothing is approved. | yes |

## F. The sample Mac

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| F1 | Turn on Airplane Mode, open a new Vetro and tap Try a Sample Mac. | The sample works. | yes |
| F2 | Dictate into it. | iOS asks for the microphone, and the words go into the page. | yes |
| F3 | Use it with VoiceOver, a hardware keyboard and an iPad. | Each control has a name, and each key arrives. | no |

## G. The open Session

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| G1 | Open a Session, leave Vetro for 20 seconds and return. | The held picture shows first. The live picture follows, and no End page comes. | yes |
| G2 | Turn off the Wi-Fi of the iPhone for 10 seconds. | The Session continues by itself, and the picture never goes black. | yes |
| G3 | Leave Vetro for an hour and return. | One line says that the picture is old, until the live one comes. | no |
| G4 | Open Control Center and take a phone call while the Mac plays sound. | The sound returns after each of them. | no |
| G5 | Use Fit on a real Mac. `docs/reference/b20-s2-device-display-contract.md` has the steps. | The windows fit, and they go back when the Session ends. | yes |
| G6 | Ask the Mac for its password while a Session is open. | The panel of the phone says who must do the next step. | yes |
| G7 | Put the palm on the screen of the iPad and draw with the Pencil. | No pill opens by accident. | no |
| G8 | Turn on Private, open Details of a Mac and lock the iPhone. Unlock it. | The same page is open again after Face ID. | no |
| G9 | Change to a second Mac while the network is off. Turn the network on. | Vetro waits and then connects. | no |
| G10 | Add the Connect widget to the Home Screen and tap it. | The Mac opens. | no |

## H. Settings and Ask in both apps

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| H1 | Open Settings on the iPhone during a Session, and turn Ask off on the Mac. | The row of Ask says what changed, with no new Session. | no |
| H2 | Find Unlock With iPhone on the Mac, turn it on and unlock the Mac from the phone. | The switch is in Settings, Approvals. The Mac unlocks. | yes |
| H3 | In Settings, Voice, choose to hold the key. Then hold the shortcut and speak. | Ask listens while the finger holds the key. | no |
| H4 | Open each page of Settings in both apps with VoiceOver. | Each control has a name and a correct place in the order. | no |

## Before the store

- The four Mac tests for the keyboard focus need an open screen. Run `DesktopReturnTests` and `DesktopAskWindowFocusTests` while nobody uses the Mac.
- Film the video for App Review with a second camera and the final build. `docs/reference/app-review-notes.md` has the order.

## The iPhone as the microphone of the Mac

Version 1.0 does not contain this part. The owner can try it in a build of their own, with `VETRO_PARTS=VETRO_WORD_LINE`. It takes about 30 minutes, and no step stops the release.

| Step | Do | Correct result |
|---|---|---|
| M1 | Open Details of a Mac on the iPhone and tap Use as Microphone. Speak. | The words arrive in Ask on the Mac. The picture of the Mac stays closed. |
| M2 | Say a request that changes something. | Each step waits for a hand on the Mac, also with Destructive steps only. |
| M3 | Put the phone on the table for 10 minutes and speak from time to time. | The words still arrive. The iPhone stays cool. |
| M4 | Take a phone call, then connect headphones. | The phone says what happened and gives one button. |
| M5 | Leave the Wi-Fi and use Tailscale on mobile data. | The words still arrive. |
| M6 | Do M1 with VoiceOver. | The phone does not hear its own voice. |
