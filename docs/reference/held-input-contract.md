# Held Input Contract

This document says what happens to a held input when the connection stops (`#247`, `#254`). It holds for keys, mouse buttons, Drag Lock, the Pencil, Simulator Fingers and the gamepad.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message number.

## Rule

- While the Mac holds an input of the phone, the Client sends a sign each 0.5 seconds. The first sign is `ControlMessage` tag 143. It goes out directly before the press, so the Host already listens when the press arrives.
- Each later sign is a `ControlMessage.ping`. One last sign with tag 143 follows the lift or the drop.
- The Host listens for silence only between the first and the last sign. Each message of the phone counts, not only the sign.
- When 2 seconds go by with no message, the Host lifts all held inputs. The Session stays.
- The Host looks again each 2 seconds until the last sign or the end of the Session. So a press that comes late out of a queue goes up too.
- The Host then tells the Client that it let go (`ControlMessage` tag 144). The Client gets this message when its network comes back.
- The Host answers the newest ping, and no input waits for this answer. When 4 pings in a row get no answer, the Client ends its hold without the message. So the phone shows the end also while the network is out.
- After such an end, the person can hold an input again at once. A late message with tag 144 does not end this new hold. The Client obeys the message again after the Host answered a new ping.

## What the person sees

- The Client ends its own hold too. A drag ends, the held modifier keys on the keyboard go off, and the gamepad shows no pressed part. So the phone never shows a hold that the Mac does not have.
- Drag Lock is a hold with no finger on the glass. It ends in the same way, and its sign at the pointer goes away.
- A finger or a mouse button that is still down does nothing until its lift. Then the person presses again.
- Nothing asks the person, and no message covers the picture.
- The Host sends tag 144 too when it lifts held inputs for another reason, for example over a covered part of the window.
- A menu command lifts each held input on the Mac before it runs. The phone ends its hold directly before it sends the command. A late tag 144 then ends no new hold.
- A step of Ask and an answer to a followed window lift each held input in the same way. The Host then tells the phone one time.
- With a locked drag, the phone refuses a menu command, so the item stays.
- When the Mac picture changes to another surface, both sides end the hold in the same way.
- When the Mac refuses input, for example for a password field, the Host lifts everything. The start and the end of the block end a locked drag, a Pencil stroke, Simulator Fingers and the gamepad on the phone too. The start and the end of a reason for only one app lift nothing.

## Limits

- Tags 143 and 144 use bit 36 (`gamepad`), because each Client with this bit sends them. With an older Client or an older Host, the Mac lifts the inputs when the connection ends, up to 30 seconds later.
- An older Host gets only the pings. The phone then still ends its own hold after 2 seconds.
- The rule compares no clock of the phone with a clock of the Mac. It works in the same way on the local network, over Tailscale and through a tunnel.
- When the connection was full, an old message with tag 144 can come after a newer answer to a ping. It then ends a new hold one time, and the person presses again.
- It is not the heartbeat of a tunnel. It never ends a Session.
- A network that stops for more than 2 seconds also lifts the inputs. This is correct, because nobody can see or stop the Mac in that time.

## Acceptance criteria

- Given a phone that disappears during a hold, then the Mac holds 0 inputs after 2 seconds, and the Session stays [criterion:SILENT-1].
- Given a phone that comes back, then it shows no hold that the Mac ended [criterion:SILENT-4].
- Given a held input, then the phone sends its signs until the lift, and an older Mac gets only the pings [criterion:SILENT-2].
- Given 2 seconds with no answer of the Mac, then the phone ends its hold, and a late message ends no new hold [criterion:SILENT-5].
- Given no hold, then silence is no event [criterion:SILENT-3].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| SILENT-1 | `hold-silent` | `Tests/NetworkAdaptersTests/SilentPhoneTests.swift` |
| SILENT-1 | `host-hold-silent` | `apps/HostMacTests/HostSilentPhoneTests.swift` |
| SILENT-4 | `client-hold-let-go`, `client-hold-command` | `apps/ClientAppleTests/HoldSignTests.swift` |
| SILENT-4 | `client-sim-keys` | `apps/ClientAppleTests/SimulatorFingersTests.swift` |
| SILENT-4 | `host-menu-lifts` | `apps/HostMacTests/HostMenuCommandTests.swift` |
| SILENT-4 | `host-ask-lifts` | `apps/HostMacTests/HostAskTests.swift` |
| SILENT-4 | `host-job-lifts` | `apps/HostMacTests/HostJobTests.swift` |
| SILENT-4 | `host-own-lift` | `apps/HostMacTests/HostSimulatorFingersTests.swift` |
| SILENT-4 | `gated-action-told` | `Tests/InputEngineTests/GatedActionTests.swift` |
| SILENT-4 | `client-hold-block`, `client-hold-one-app` | `apps/ClientAppleTests/GamepadTests+States.swift` |
| SILENT-2 | `client-hold-sign`, `client-hold-phone-keyboard`, `client-hold-older`, `client-hold-again`, `client-hold-surface` | `apps/ClientAppleTests/HoldSignTests.swift` |
| SILENT-5 | `client-hold-silent-mac` | `apps/ClientAppleTests/HoldSignTests.swift` |
| SILENT-2 | `hold-wire` | `Tests/CoreProtocolTests/HoldProtocolTests.swift` |
| SILENT-3 | `hold-ended` | `Tests/NetworkAdaptersTests/SilentPhoneTests.swift` |
