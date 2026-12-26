# B22/S3 Dark Screen and Closed Lid Probe

This document gives the facts, the two probes and the steps for the owner for `#167` and `#249`.
The code for `#167` exists and is off (`docs/reference/b22-s4-black-screens-contract.md`). No code changes the lid rule yet.

## Facts for the dark screen (`#167`)

| Way | Result | Decision |
|---|---|---|
| Color table of the display (`CGSetDisplayTransferByTable`) | An Apple engineer reports that it has no effect on the built-in display of an M5 Max with macOS 27.3. The call still reports success | Not usable |
| Brightness 0 | Private functions. On an M5 Max, the built-in display accepts it, and an external display does not. The value stays after a crash | Later, with an ADR |
| Display sleep | It stops the capture with error `-3815` (`docs/reference/b18-s2-lock-screen-probe.md`) | Not usable in a Session |
| `CGDisplayCapture` | It takes the display from all other apps | Not usable |
| A black window on each display | Public. The capture leaves the window out with `SCContentFilter(display:excludingApplications:exceptingWindows:)` | Candidate |

- The black window gives privacy. The light of the display stays on, so it saves almost no power. The text of the setting must say this.
- The pointer of the Mac still shows on the black window.
- The window needs a process of its own. When Vetro stops, this process ends, and the screen comes back with no repair at the next start.
- The window level is 1501, so the Lock Screen of macOS stays in front of it.
- `HostWindowGeometryChecker` takes the first window at a point. It must ignore the black window, or each click on a single window fails.

## Facts for the closed lid (`#249`)

| Way | Result | Decision |
|---|---|---|
| Power assertions of macOS | The SDK says that they do not stop the sleep of a closed lid | Not sufficient |
| `kPMSetClamshellSleepState` on the power port | No root is necessary. Apple does not document the selector. The value stays after a crash until a restart of the Mac | Candidate, with an ADR |
| `pmset disablesleep` | It needs root, it survives a restart, and it also stops the sleep at a low battery | Not usable |
| Power cable and a real external display | Public. macOS keeps the Mac awake on its own | Works now |

- With a closed lid, the built-in display goes away. The Session needs Vetro Display.
- The Mac stays unlocked behind the closed lid. The setting must say this, and the Mac must lock at the end of such a Session.
- macOS can set the same value itself, for example when a display goes away. So Vetro must set it again after each change of a display or of the power.
- Below 20 percent battery or at the heat level `serious`, the Mac must lock and sleep, and the phone must say why.

## Probe for the dark screen

`scripts/probe-dark-screen.sh` reads the displays and changes nothing. `--cover` shows the black window for 10 seconds and measures the light of the picture.
Press a key to take the window away. A click also does it, but the click goes to the app below the black window. The process also ends on its own.

Before the first step, give Terminal two permissions in System Settings: Screen Recording and Input Monitoring. Then quit Terminal and open it again.
Without them, the script shows no window and names the permission. For steps 1 and 2, put a white window on each display.

| Step | Action | Expected | Result |
|---|---|---|---|
| 1 | Run `scripts/probe-dark-screen.sh --cover`. Look at each display. | Each display is black, and the pointer shows | not measured |
| 2 | Read the lines `without` and `with` of step 1. | `without` is equal to `before`. `with` is near 0 | not measured |
| 3 | Run step 1 again, and press a key. | The screen comes back at once, and the line says `process 0` | not measured |
| 4 | Run `scripts/probe-dark-screen.sh --cover 20`, and press Control-Command-Q. Use only the keyboard until the desktop shows. | The Lock Screen shows, and the password works. The line `window process ended` has a later time than the lock | not measured |
| 5 | Run `scripts/probe-dark-screen.sh --cover --crash`. | The line `The window was gone after` has less than 1 second | not measured |
| 6 | Run step 1 with a playing video. | On the display with the video, the count of frames for `without` is within 10 percent of `before`, or 3 frames | not measured |

Each step can change one value in the code:

| Step | Value | Place |
|---|---|---|
| 1 and 4 | The window level, now 1501. It must be above all apps and below the Lock Screen | `level` in `Sources/VirtualDisplayRuntime/Helper/SystemBlackWindows.swift` |
| 2 | The pause until macOS lists the helper, now 10 times 100 ms. When the line `cover process` ends with `false`, make it longer | `listAttempts` and `listPause` in `Sources/CapturePipeline/ScreenCaptureAdapter.swift` |
| 3 | The distance of a move, now 40 points in 1 second | `distance` and `time` in `apps/HostMac/BlackScreens/PersonAtTheMac.swift` |
| 5 | The time until the Mac app ends the helper by force, now 1 second | `endLimit` in `Sources/VirtualDisplayRuntime/BlackScreensHold.swift` |

Step 5 also gives the time that macOS keeps the window of a dead process. The Mac app changes the picture back when the process ends.
When this time is more than 100 ms, the phone can show black for a moment at the end. Then `giveBack` in `apps/HostMac/BlackScreens/HostBlackScreens.swift` must also wait for the window.
When a line of step 3 shows a process other than 0 for your own key, stop. The rule for a person at the Mac is then wrong.
When all steps pass, delete the key `uk.co.comonad.vetro.host.blackScreens` and its check in `HostAppBootstrap.makeBlackScreens`.

## Probe for the closed lid

`scripts/probe-closed-lid.sh` reads the lid, the power and the displays, and it changes nothing. `--hold` asks macOS to ignore the lid.
The script brings the normal lid rule back at its end, after Control-C and after a crash of the probe. When the line `normal lid rule: back` does not show, run `--release`.
Each line has `rule=sleep` or `rule=ignore` from macOS. macOS can change this value only when the lid moves, so read it on the lines with `lid=closed`.

Before the first step, save your work, stop builds, disconnect external displays and put the Mac on a hard table.
For steps 2 to 5, open a Session on the phone with Vetro Display on.

| Step | Action | Expected | Result |
|---|---|---|---|
| 1 | On battery, run `--control 2`. Close the lid for 1 minute. | The report has `Clamshell Sleep` | not measured |
| 2 | On battery, run `--hold 6`. Close the lid for 5 minutes. Type and click on the phone. | The picture continues, and the longest gap is below 5 seconds | not measured |
| 3 | On the power cable, do step 2 again. | The same | not measured |
| 4 | Do step 2 on the cable, and disconnect the cable after 1 minute. | The same. A line with `rule=sleep` shows that macOS took the value back | not measured |
| 5 | Do step 2, and open the lid before the end. | The picture continues, and `displays` has no `m` | not measured |
| 6 | Run `--release`, then run `--control 2` on battery and close the lid for 1 minute. | The report has `Clamshell Sleep` | not measured |

Steps 2 to 5 pass when the report has no sleep line while the lid is closed. The value `heat` must stay below `serious`.
When step 2 fails, stop. The owner then decides if Vetro offers only the way with a display and a power cable.

## Decisions

1. Privacy with the light of the display on is sufficient for the first version of `#167`. The page says it in plain words.
2. For `#249`, the Mac can stay unlocked behind the closed lid during a Session. It always locks at the end of the Session. This is also true after a lost connection and with the choice Do Nothing.

No code for `#249` exists, because step 2 of its probe decides the design. macOS can sleep although it accepted the lid rule. Then only the way with a power cable and a display is left.
