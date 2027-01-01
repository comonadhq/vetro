# Phone Microphone Contract

This document gives the rules for the voice from the phone to the Mac apps (`#248`). `docs/adr/0029-phone-microphone.md` holds the open decision about the device on the Mac.

## State of the work

- The question, the voice in the Session, the indicators and the ends are in the code and in the tests.
- No product code has a real device on the Mac or a real capture on the phone. So neither side offers the feature, and no person sees a part of it.
- Version 1.0 ships in this state. No function and no search result offers the phone microphone, as ADR 0029 D1 decides.
- A release has no part of the code in the Client. The build condition `VETRO_CALL_MICROPHONE` is off there, and `scripts/verify-client-release-archive.sh` checks it.
- This contract is only about other Mac apps. Ask gets words and no sound (`word-line-contract.md`).
- After a test on a real Mac, the Mac gets its device behind `VirtualMicrophoneFeeding` and `MicrophoneDemandObserving`. The phone gets its capture behind `VoiceCapturing`.

## Question

- The Mac sends the full list of the apps that listen, with a number (`ControlMessage` tag 141). The phone answers for that number (tag 142). An answer for an older number does nothing.
- The phone asks one time for each app, and it forgets the answer at each stop, lock, background and end of the Session. The voice starts only after a tap on `Allow`.
- All apps hear the same device. So the voice is on only while the person allowed each app on the list. A new app makes the voice silent until the answer.
- The Mac gives each app its own number, from its code signature or its process. The phone keeps the answer for that number, because an app can choose its name. Two apps with one name ask two times.
- An app with no name shows as `A Mac app`. A list with more than 8 apps ends with the number 0, and the phone asks for it each time.
- `Don’t Allow` holds until that app stops to listen.
- A stop on the phone or on the Mac forgets each app that the person allowed in this Session. This also holds for an app that does not listen now.

- `Allow` holds only for the exact question that was on the screen for 0.7 seconds. A question has the number of its list. When the list changes, a tap for the older question does nothing, and the time starts again. A page of Vetro over the question also starts the time again. A question that fades out starts no time for the next one.

## Voice

- A packet is Opus with 48 kHz, 1 channel and 20 ms, in the audio lane of the encrypted Session.
- The Mac plays a packet only while the microphone is on. It drops each packet with another codec, rate or number of channels.
- Both sides agree to bit 37 (`microphone`) before the first packet. An older Mac ends the Session at such a packet.
- The microphone and a dictation use the same input, so the start of one ends the other.
- The Mac gives each voice packet to the device at once. A slow request of the phone does not hold the voice back.

## Indicators

- The capture starts only after three things: the Session, the answer of the person and the red badge on the screen. When the phone cannot show the badge, the capture does not start, and the phone says so.
- The red badge has its own window above each page, panel and message. It is at the top in the middle, it stays open, and one tap on it stops the microphone. Only the badge takes a touch there.
- The badge shows from the start of the capture until its end. When the bar of the `Gamepad` form is at the top, the badge is below it. The tools of the V button and a panel for an answer open below the badge.
- The badge takes no tap for 0.7 seconds after the start. So a double tap on `Allow` does not stop the microphone.
- The cover of the app switcher does not hide the badge, because the capture goes on there and the badge shows nothing of the Mac.
- The Mac shows a microphone in its sharing badge, and a row with `Stop` in the menu bar.
- The orange point of iOS shows too. An app cannot hide it.

## End

Each end stops the capture first, before the phone waits for the network. A capture that starts too late, after an end, stops at once.

These ends stop the microphone, and the device on the Mac then gives silence:

- No app listens, or a new app starts to listen.
- A tap on the badge, or `Stop` on the Mac.
- View-Only, the background, a Privacy Lock and a phone call.
- A lock of the Mac, or a stop of the sharing on the Mac.
- The end of the Session.

After the background, a lock or a phone call, the phone asks again. Control Center and a question of iOS do not end the voice.

When View-Only ends, the phone gets the question again. The same holds after an unlock of the Mac, and after the phone chooses a display again. In that time, no name of an app goes to the phone. `Stop` on the Mac holds until no app listens. Then the phone asks again for each app.

## Acceptance criteria

- Given an app that listens, then the voice starts only after a tap, and a new app asks again [criterion:MIC-ASK-1].
- Given the microphone, then each packet of the phone reaches the device in the Session [criterion:MIC-VOICE-1].
- Given each end, then the device closes one time and gets no more voice [criterion:MIC-END-1].
- Given a side with no real device or capture, then it offers neither the feature nor a function [criterion:MIC-OFFER-1].
- Given the messages, then each one keeps its bytes and its limits [criterion:MIC-WIRE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MIC-ASK-1 | `mic-ask`, `mic-new-app`, `mic-same-name`, `mic-mac-revision`, `mic-laws` | `Tests/CoreProtocolTests/MicrophoneConsentTests.swift` |
| MIC-ASK-1 | `mic-exact` | `Tests/CoreProtocolTests/MicrophoneConsentTests.swift` |
| MIC-ASK-1 | `client-mic-exact`, `client-mic-shown`, `client-mic-fading` | `apps/ClientAppleTests/MicrophoneTests.swift` |
| MIC-VOICE-1 | `client-mic-allow`, `client-mic-start`, `client-mic-problem`, `client-mic-badge`, `client-mic-badge-rest`, `client-mic-no-badge` | `apps/ClientAppleTests/MicrophoneTests.swift` |
| MIC-VOICE-1 | `mic-badge-tools` | `apps/ClientAppleTests/MicrophoneBadgePlaceTests.swift` |
| MIC-VOICE-1 | `mic-badge-width` | `apps/ClientAppleTests/MicrophoneBadgeWidthTests.swift` |
| MIC-VOICE-1 | `host-mic-voice` | `apps/HostMacTests/HostMicrophoneTests.swift` |
| MIC-VOICE-1 | `mic-dispatch` | `Tests/NetworkAdaptersTests/PhoneVoiceDispatchTests.swift` |
| MIC-END-1 | `mic-phone-end`, `mic-mac-end`, `mic-forget`, `mic-stop-all` | `Tests/CoreProtocolTests/MicrophoneConsentTests.swift` |
| MIC-END-1 | `client-mic-end`, `client-mic-hidden`, `client-mic-late`, `client-mic-first` | `apps/ClientAppleTests/MicrophoneTests.swift` |
| MIC-END-1 | `host-mic-end`, `host-mic-view-only`, `host-mic-names`, `host-mic-waiting` | `apps/HostMacTests/HostMicrophoneTests.swift` |
| MIC-OFFER-1 | `client-mic-offer`, `client-mic-no-function` | `apps/ClientAppleTests/MicrophoneTests.swift` |
| MIC-OFFER-1 | `host-mic-offer` | `apps/HostMacTests/HostMicrophoneTests.swift` |
| MIC-WIRE-1 | `mic-wire`, `mic-list`, `mic-negotiated` | `Tests/CoreProtocolTests/MicrophoneProtocolTests.swift` |

## Not in the code

- The capture on the phone needs the cancellation of the echo of the Mac sound. Only an iPhone shows if it works.
- The device on the Mac needs a buffer that follows the clock of the phone, because the two clocks are never the same.
- The text of the iOS question names typing on the Mac and asking for a step (`voice-phone-contract.md`). It must also name the voice for Mac apps before the capture ships.
- A person can move the controls of the gamepad on a phone on its side. The red badge then lies over a part of `Original Places` and `Done`.
- The red badge covers a part of a message at the top. With the largest text, it hides most of the first line.
- No person measured the delay of the voice.
