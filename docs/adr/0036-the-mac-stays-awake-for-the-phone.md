# 0036. The Mac stays awake for the phone only after a yes and only on power

Status: Accepted
Date: 2026-12-31
Ticket: none
Supersedes: none
Amends: none

## Context

A sleeping Mac does not answer through Tailscale or Cloudflare. Vetro holds the Mac awake only during a Session (`HostSessionHold`). So a person can finish the setup, leave the house and get no answer.

`B14` rejected one global hold, because it uses energy and hides a choice from the owner.

## Decisions

### D1. One switch, off at first

Remote Access has the switch Stay Awake for Your Phone. It is off until the person turns it on. No update and no phone can turn it on.

### D2. Four facts must be true

The Host holds the Mac awake only when the person said yes, the Mac has power, Sharing is on and a device is paired. `holdsMacAwake` is one pure function. Each change of a fact runs it again. A quit ends the hold.

### D3. The hold stops only the sleep by itself

It uses the public assertion against idle sleep of the system. The display still turns off, and the lock still works. A closed lid, the Sleep command and a flat battery still put the Mac to sleep.

### D4. Vetro offers it one time

The last page of the setup has the switch. An owner who finished the setup before this version gets one question in Remote Access. It comes when a way from outside works. Each answer ends the question for good.

## Domain and effects

Terms. Host, Session, Sharing, Pairing

```domain
context Host
agg  AwakeHold @ apps/HostMac/Power/HostAwakeHold.swift: HostAwakeHold
inv  AP1 AwakeHold: a hold needs a yes, power, Sharing and a paired device
step holdsMacAwake : HostAwakeFacts -> Bool
law  L1 AP1 nobody gets a hold without a yes   check: tla AwakeOnPower.NobodyStaysAwakeWithoutAYes
law  L2 AP1 no hold runs on the battery   check: tla AwakeOnPower.NoHoldOnTheBattery
law  L3 AP1 no hold runs for nobody   check: tla AwakeOnPower.NoHoldForNobody
```

## Consequences

- A Mac with the switch on uses more energy.
- The Session Hold does not change. Both holds can be active together.
- The last page of the setup and Remote Access say that the Mac must be awake.

## Alternatives considered

- Turn it on by itself after a sign-in to Tailscale. Rejected because it costs energy that nobody agreed to.
- Hold also on the battery. Rejected because the owner then finds an empty MacBook.
- Wake the Mac from the phone. Rejected for now, because it needs a permission of Apple and works only on the same network.
