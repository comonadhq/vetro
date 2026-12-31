# The first day on real devices

This list has each step of the plan `docs/plans/first-day-journey.md` that no simulator can prove. One person does it before the release. It needs an iPhone, an iPad, a Mac and about 90 minutes.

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
| C3 | Look at the app switcher on each level. | No level shows the Mac there. | yes |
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
| E3 | Send it and do nothing for 1 minute. | The Mac says that the phone did not open Vetro. Nothing is approved. | yes |

## F. The sample Mac

| Step | Do | Correct result | Stops the release |
|---|---|---|---|
| F1 | Turn on Airplane Mode, open a new Vetro and tap Try a Sample Mac. | The sample works. | yes |
| F2 | Dictate into it. | iOS asks for the microphone, and the words go into the page. | yes |
| F3 | Use it with VoiceOver, a hardware keyboard and an iPad. | Each control has a name, and each key arrives. | no |

## Before the store

- The four Mac tests for the keyboard focus need an open screen. Run `DesktopReturnTests` and `DesktopAskWindowFocusTests` while nobody uses the Mac.
- Film the video for App Review with a second camera and the final build. `docs/reference/app-review-notes.md` has the order.
