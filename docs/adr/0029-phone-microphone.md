# 0029. The Mac apps get the phone microphone only through an optional audio plug-in

Status: Accepted
Date: 2026-12-25
Ticket: #248
Supersedes: none
Amends: none
Amended by: 0037

## Context

A person controls a Mac from far away and joins a call on it. The Mac apps then need the voice from the phone, and an app takes a voice only from an audio input device. The question of `#248` is: can macOS 27 give all apps such a device with no installed part?

The answer is no. The table has each way that the documents of Apple and the macOS 27.3 SDK show.

| Way | Installed part | All apps hear the voice | Source |
|---|---|---|---|
| Audio plug-in of Core Audio | Yes, in `/Library/Audio/Plug-Ins/HAL` | Yes, with their usual microphone permission | [Apple sample](https://developer.apple.com/documentation/coreaudio/creating-an-audio-server-driver-plug-in), `AudioServerPlugIn.h:19-60` |
| Shared device with a tap on our own sound | No | No. An app needs the System Audio Recording permission | [Apple guide](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps), `AudioHardware.h:1988` |
| `AudioDriverKit` | Yes, a driver | No. It supports only physical devices | [Apple guide](https://developer.apple.com/documentation/audiodriverkit/creating-an-audio-device-driver) |
| Continuity microphone | No | Yes, but only with a locked iPhone | [Apple support](https://support.apple.com/en-us/102546) |
| Plug-in in the folder of the user | Yes, with no administrator | No source shows that macOS loads it | `AudioServerPlugIn.h:22` |
| New interface of macOS 26 or 27 | No | No. The only new type is for sound output on iOS | `AudioServerPlugIn.h:1165-1185` |

The shared device is the only way with no installed part that looks possible. One public report measured it on macOS 15.8.1. The device showed in the menu of a call app, and an app with only the microphone permission got 287,744 samples of silence. The same app then got the voice through a plug-in. Nobody published this test for macOS 27, and no test ran for this ADR.

## Decisions

### D1. The Host offers an optional audio plug-in, in the first update after version 1.0

`Vetro Microphone` is a small plug-in with our own code. The person installs it from Vetro for Mac with one administrator approval. It is off after the installation of the Host, and each other function works without it.

The owner selected this way on 25 December 2026, because the plug-in is a part that runs outside the Host.

Version 1.0 has no plug-in and no certificate for it. Its Host does not offer the feature bit. No page, function, search result or store text of version 1.0 offers the phone microphone.

> Amended 2026-12-31: D1 is only about other Mac apps. Ask Vetro gets the words of a phone and not its sound (ADR 0037). The plug-in ships when it passes its own test on a real Mac, and no build before that has a part of it. The unused code of the voice in the Client is behind the build condition `VETRO_CALL_MICROPHONE`, which is off in Release.

### D2. The voice goes only after a tap on the phone

When a Mac app starts to listen, the phone shows the name of the app and asks. The voice starts only after a tap on `Allow`. Vetro shows `A Mac app` when it does not know the name. The answer holds for the code signature of the app and not for its name.

### D3. The voice stays in the encrypted Session

The Client sends Opus with 48 kHz, 1 channel and 20 ms for each packet in the audio lane of the Session. It sends no packet before both sides agree to the feature bit, because an older Host ends the Session at such a packet.

### D4. Both sides show the microphone, and each end is silent

The phone and the menu bar of the Mac show the microphone while it is on. A tap on either one stops it. The app in the background, a Privacy Lock, a call on the phone and the end of the Session stop it too. After an end, the Mac apps hear silence and not the last sound.

## Domain and effects

Terms. Host, Client, Session

```domain
context Host
agg  PhoneMicrophone @ Sources/CoreProtocol/MacMicrophone.swift: MacMicrophone
inv  MIC1 PhoneMicrophone: the device gives the voice only while the person allowed each app that listens
inv  MIC2 PhoneMicrophone: each end closes the device one time, and it then gives silence
cap  VirtualMicrophonePort [env] @ apps/HostMac/Productivity/HostSessionController+Microphone.swift: open(write), play(write), close(write)
cap  VoiceCapturePort [env] @ apps/ClientApple/State/WorkspaceStore+Microphone.swift: start(read), stop(write)
law  L1 MIC1 an answer for an older list opens nothing   check: prop mic-laws
law  L2 MIC2 a stop on either side closes the device one time   check: prop mic-mac-end
```

## Consequences

- With D1, all call apps work with no change in them. The device stays in the list after the Host stops, and it then gives silence.
- A Mac that a company manages, or a person with no administrator password, cannot install the plug-in.
- Version 1.0 ships no phone microphone, and D2 to D4 wait for the plug-in. Dictation on the phone already types with the voice.
- The first update needs a `Developer ID Installer` certificate, a second signed package and a remove button.

## Options that the owner compared

| | A. Optional plug-in | B. Shared device | C. No phone microphone |
|---|---|---|---|
| Who hears the voice | Each Mac app with its microphone permission | Only an app with the System Audio Recording permission | Nobody |
| Installer | A second signed package in Vetro for Mac | None | None |
| Administrator password | At the installation, at each update of the plug-in and at the removal | Never | Never |
| Notarization | The package and the plug-in, at each release that changes them | No change | No change |
| New certificate | `Developer ID Installer`, from the Apple account of the owner | None | None |
| Restart of the audio service | At installation, update and removal. All sound stops for approximately 1 second | Never | Never |
| Removal | Our own remove button. The plug-in stays when a person deletes the Host only | The Host removes its device when it stops. Nobody tested if the device stays after a crash | Nothing to remove |
| Work that stays | A new component in C, a version check, tests with each macOS version | A test on macOS 27, then a device in the Host | None |
| Largest risk | A damaged installation can stop the sound of the Mac until a restart | A person sees the device in the menu, and the other side hears nothing | A call from the phone needs a phone call |

The owner selected A, as an install button that is off by default. Only A works for each call app, and the plug-in changes only rarely after its first release. B fails without a message for most apps, and this is worse than no microphone. C keeps the voice of the phone out of each call.

## Parts that hold with each way

These parts do not depend on the way of the voice into the Mac apps. They are in the code of version 1.0, but nothing starts them before a real device exists.

- The question on the phone for each app that listens.
- The voice in the encrypted Session, with its feature bit.
- The indicator on the phone and on the Mac.
- The end of the voice.

## Alternatives considered

- Select the new device as the input of the Mac automatically. Rejected because the apps then record silence after a crash of the Host. The person selects the device in the call app.
- Start the voice when a Mac app listens, with no question. Rejected because each Mac app with a microphone permission can then hear the room of the phone.
- Copy one of the open plug-ins with a GPL license. Rejected because this repository has the MIT license.
