# Simulator Fingers Contract

This document gives the rules of `Simulator Fingers` (`#163`). With it, two fingers on the Mac picture are two fingers in the iPhone Simulator.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Which app

The front app of the Mac decides if the mode works. `SimulatorInFront` holds the rule (`Sources/InputEngine/SimulatorInFront.swift`).

| Front app | Bundle name | Version | Mode |
|---|---|---|---|
| Device Hub | `com.apple.dt.Devices` | 27.3 or later | Works |
| Device Hub | `com.apple.dt.Devices` | 27.0 to 27.2 | Off. The Client asks for Xcode 27.3 or later |
| Simulator | `com.apple.iphonesimulator` | each version | Works, with a held Option key |
| Another app, also Xcode | each other name | | Off |

- Xcode 27 shows the iPhone Simulator in Device Hub. The release notes of Xcode 27.3 say that Device Hub takes two fingers from a mouse with Option. The notes of Xcode 27 name this as a missing function.
- The version comes from the front app itself. The Host reads it one time for each running process, so an update of Xcode counts at the next start of Device Hub. The Host compares the numbers, so 27.10 is later than 27.3.
- Xcode can show a simulated iPhone in a preview. Its bundle name does not say if the preview shows, so the mode is off there.

## Two fingers

- The Client sends the places of both fingers with each move (`InputEvent` tag 21). When the fingers lift, it sends the same tag with no places.
- The Host makes the mouse events. The Client does not know the center of the simulated screen, and a lost connection leaves no key down on the Mac.
- Device Hub puts the second touch opposite the first one, with the center of the simulated screen between them. Shift moves both touches together.
- So a gesture starts at the center of the simulated screen, not below the fingers. The slide, the turn and the distance are those of the fingers (`Sources/InputEngine/MirroredFingers.swift`).
- Each message gives at most one drag. macOS can join two drags that come together, and a lost Shift drag moves both touches to a wrong place. So the Host sets the mark against this on each mouse event.
- At the start of each gesture, the Host asks through Accessibility what is at both fingers and at the place of the press (`Sources/AccessibilityReader/SimulatedScreen.swift`). All three must be the same simulated screen.
- A finger beside that screen, or another window over the press, stops the gesture until the fingers lift.
- When the Simulator gives no answer, the gesture starts at the first finger. The Host also does this until it finds a simulated screen for the first time. Nobody tried the role of that element with Xcode 27.3 yet.
- For the older Simulator app, the Host holds the Option key during the gesture. Each end lifts it.

## One finger

- In the mode, one finger on the picture is one finger in the Simulator, also with Pointer. A tap taps, a finger that rests touches after 80 ms, and a drag drags.
- The Client waits 80 ms for a second finger before it touches. So two fingers that land together give no tap.
- A third finger does nothing. The Simulator has no gesture with three fingers.
- A pinch does not zoom the picture in this mode. Zoom in This Mac still works.

## Client

- The tile is in This Mac, and the page closes with the tap. It shows while the Simulator is in front, while the mode is on, and when a person comes from the search. A line below the tiles gives the reason when the mode cannot work. A mode that is on always goes off.
- The choice stays on this device. The mode stops when another app comes to the front, and it comes back with the Simulator.
- A blue badge shows while the mode works, at the top in the middle of the picture. A tap on it ends the mode.
- 4 seconds after the start of the mode, the badge becomes a small symbol. It stays small when another message, a panel or a card shows or closes. It then covers only 44 points at the top of the picture. A tap opens it again. VoiceOver always has the button that stops the mode.
- A drag that started before the mode ends as a drag. The mode takes the next touch after it.
- While a finger is in the Simulator, a touch on the trackpad does nothing. While a finger is on the trackpad, a finger on the picture does nothing. `docs/reference/touch-owner-contract.md` has all pairs.
- A start of this mode ends `Draw With Pencil` and `Gamepad`.
- While a finger touches the picture, the picture does not move below it.
- The arrow of the Client goes away for a finger on the picture. It shows again for the trackpad and for a mouse.
- The Host sends the state of the Simulator each time when the Client comes back, also when nothing is in front.

## Gate

- Two fingers pass the gate of a key press. The gate reads View-Only, a lock, Secure Input, the surface revision and the end of the Session.
- Held keys and buttons go up before two fingers land, on the Mac and on the phone. While they are down, no other pointer message moves them.
- Another front app, a sheet, View-Only, another model, the badge and each end of the Session lift the fingers one time.

## Acceptance criteria

- Given two fingers that pinch, turn or slide, then the Simulator gets two touches that do the same [criterion:SIM-PINCH-1].
- Given one finger, then the Simulator gets one touch. Given two fingers that land together, then it gets no tap [criterion:SIM-TOUCH-1].
- Given another front app or an older Xcode, then the mode is off and the Client says why [criterion:SIM-FRONT-1].
- Given each end of the mode, then 0 fingers and 0 modifier keys stay down on the Mac [criterion:SIM-END-1].
- Given View-Only, a lock or a place beside the simulated screen, then the Host sends 0 events [criterion:SIM-GATE-1].
- Given the messages, then each one keeps its bytes, its direction and bit 34, and an older peer gets none [criterion:SIM-WIRE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| SIM-PINCH-1 | `sim-fingers-pinch`, `sim-fingers-follow`, `sim-fingers-no-screen`, `sim-fingers-flags` | `Tests/InputEngineTests/SimulatorFingersTests.swift` |
| SIM-PINCH-1 | `sim-screen-found`, `sim-screen-missing` | `Tests/AccessibilityReaderTests/SimulatedScreenTests.swift` |
| SIM-PINCH-1 | `client-sim-pinch` | `apps/ClientAppleTests/SimulatorFingersTests.swift` |
| SIM-TOUCH-1 | `sim-engine-one`, `sim-engine-two`, `sim-engine-late`, `sim-engine-random` | `apps/ClientAppleTests/SimulatorFingerEngineTests.swift` |
| SIM-TOUCH-1 | `client-sim-hold`, `client-sim-drag`, `client-sim-held` | `apps/ClientAppleTests/SimulatorFingersTests.swift` |
| SIM-FRONT-1 | `sim-front-version` | `Tests/InputEngineTests/SimulatorFingersTests.swift` |
| SIM-FRONT-1 | `host-sim-state`, `host-sim-return`, `host-sim-version` | `apps/HostMacTests/HostSimulatorFingersTests.swift` |
| SIM-FRONT-1 | `client-sim-front`, `client-sim-switch`, `client-sim-arrow`, `client-sim-voiceover` | `apps/ClientAppleTests/SimulatorFingersTests.swift` |
| SIM-END-1 | `sim-fingers-release`, `sim-fingers-again`, `sim-fingers-older-app`, `sim-fingers-alone`, `sim-fingers-typing`, `sim-fingers-retry` | `Tests/InputEngineTests/SimulatorFingersTests.swift` |
| SIM-END-1 | `client-sim-release`, `client-sim-fault` | `apps/ClientAppleTests/SimulatorFingersTests.swift` |
| SIM-GATE-1 | `sim-fingers-gate`, `sim-fingers-covered` | `Tests/InputEngineTests/SimulatorFingersTests.swift` |
| SIM-GATE-1 | `host-sim-lock` | `apps/HostMacTests/HostSimulatorFingersTests.swift` |
| SIM-WIRE-1 | `sim-fingers-wire`, `sim-state-wire`, `sim-fingers-negotiated` | `Tests/CoreProtocolTests/SimulatorFingersProtocolTests.swift` |
| SIM-WIRE-1 | `client-sim-older` | `apps/ClientAppleTests/SimulatorFingersTests.swift` |

## Walk of the owner

Nobody used this mode with a real Device Hub yet. The rule of Device Hub comes from its program files, and Apple does not document the center or Shift. A person does these steps with Xcode 27.3 or later:

1. Open a map in a simulated iPhone. Turn on `Simulator Fingers` in This Mac.
2. Pinch, turn and slide with two fingers. The map must zoom, turn and move with the fingers, and two gray dots must show.
3. Do the same with a turned device, with a zoomed Device Hub window and with an iPhone Duo.
4. Pinch, and lock the iPhone during the pinch. No touch and no Option key can stay down on the Mac.
5. Turn off the setting for two fingers in the settings of Device Hub. The mode then gives only one touch, and Vetro cannot see this.
