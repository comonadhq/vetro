# Held Input Contract

This document says what happens to a held input when the phone disappears (`#247`). It holds for keys, mouse buttons, the Pencil, Simulator Fingers and the gamepad.
`docs/adr/0011-protocol-versions-for-v1-features.md` holds the message number.

## Rule

- While the Mac holds an input of the phone, the Client sends a sign each 0.5 seconds (`ControlMessage` tag 143). It sends the first sign directly before the press, so the Host already listens when the press arrives. It sends one last sign after the lift.
- The Host listens for silence only between the first and the last sign. Each message of the phone counts, not only the sign.
- When 2 seconds go by with no message, the Host lifts all held inputs. The Session stays.
- The Host looks again each 2 seconds until the last sign or the end of the Session. So a press that comes late out of a queue goes up too.
- The Host then tells the Client that it let go (`ControlMessage` tag 144). The Client gets this message when its network comes back.

## What the person sees

- The Client ends its own hold too. A drag ends, the held modifier keys on the keyboard go off, and the gamepad shows no pressed part. So the phone never shows a hold that the Mac does not have.
- A finger that is still down does nothing until its lift. Then the person presses again.
- Nothing asks the person, and no message covers the picture.
- When the Mac picture changes to another surface, both sides end the hold in the same way.

## Limits

- The sign uses bit 36 (`gamepad`), because each Client with this bit sends it. A Client or a Host without the bit keeps the older behavior: the inputs go up when the connection ends, up to 30 seconds later.
- The rule needs no answer from the phone and no clock of the phone. It works in the same way on the local network, over Tailscale and through a tunnel.
- It is not the heartbeat of a tunnel. It never ends a Session.
- A network that stops for more than 2 seconds also lifts the inputs. This is correct, because nobody can see or stop the Mac in that time.

## Acceptance criteria

- Given a phone that disappears during a hold, then the Mac holds 0 inputs after 2 seconds, and the Session stays [criterion:SILENT-1].
- Given a phone that comes back, then it shows no hold that the Mac ended [criterion:SILENT-4].
- Given a held input, then the phone sends its sign until the lift, and an older Mac gets none [criterion:SILENT-2].
- Given no hold, then silence is no event [criterion:SILENT-3].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| SILENT-1 | `hold-silent` | `Tests/NetworkAdaptersTests/SilentPhoneTests.swift` |
| SILENT-1 | `host-hold-silent` | `apps/HostMacTests/HostSilentPhoneTests.swift` |
| SILENT-4 | `client-hold-let-go` | `apps/ClientAppleTests/HoldSignTests.swift` |
| SILENT-2 | `client-hold-sign`, `client-hold-older`, `client-hold-again`, `client-hold-surface` | `apps/ClientAppleTests/HoldSignTests.swift` |
| SILENT-2 | `hold-wire` | `Tests/CoreProtocolTests/HoldProtocolTests.swift` |
| SILENT-3 | `hold-ended` | `Tests/NetworkAdaptersTests/SilentPhoneTests.swift` |
