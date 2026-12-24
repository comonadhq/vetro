# Power and wake requests of the phone

This contract gives the facts of issue #211.
A quick action is a Lock or a Sleep with no Session. A wake sends the start signal to a Mac on the local network.
Both come from Siri, Shortcuts, Control Center or a widget.

## A phone that locks

- `DeviceLockWatch` listens for the lock of the phone while a quick action or a wake runs (`apps/ClientApple/Security/DeviceLockWatch.swift`). At the lock it stops the request at once.
- The watch is a part of each request. So it also works with no app window and with no app process before the request.
- After the lock, the person reads "Unlock this device to access paired Hosts.".

## Acceptance criteria

- Given a phone that locks during a quick action or a wake, then the phone sends nothing more [criterion:PHONE-REQ-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| PHONE-REQ-1 | `fallback-ends-at-lock` | `apps/ClientAppleTests/PhonePowerRequestTests.swift` |
