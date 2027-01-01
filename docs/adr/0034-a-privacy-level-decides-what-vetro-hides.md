# 0034. A privacy level decides what Vetro hides and when it asks for Face ID

Status: Accepted
Date: 2026-12-31
Ticket: none
Supersedes: none
Amends: 0013, 0022, 0023

## Context

App Lock locked at each inactive moment, also for Control Center or a call. It closed each open page, showed a page with the logo and waited for a tap. The cover of the app switcher was a page with the logo too, with App Lock on and off.

The owner asked for a blur in place of that page, and for one privacy level that is low at first. A person can raise it.

A blur can leave text readable. A test on real screens of the app gave the limit. At 24 color cells on the short side, nobody reads a normal screen. A person who zoomed the Mac to 8 times still reads large text there. At 12 cells, text recognition finds 0 words, but a person still read "PIN 482". At 8 cells, a person reads nothing.

## Decisions

### D1. One setting has three levels, and Relaxed is the default

| Level | Cover | App Lock | Face ID before Vetro acts on the Mac | Window buttons |
|---|---|---|---|---|
| Relaxed | Soft blur | Off | One time for each visit | No check |
| Private | Strong blur | On | One time for each visit | No check |
| Strict | Plain page | On | Before each approval, password and unlock | Check |

Customize keeps each single choice, also the choice Never of ADR 0013. A choice that fits no level shows as Custom.

### D2. The cover is a still picture of a few color cells

Vetro averages the screen to a small grid of colors and draws it large and smooth, below a veil of the page color. The full picture does not stay in memory.

- Soft blur has 24 cells on the short side, divided by the zoom, and 8 at least.
- Strong blur has 8 cells.
- The plain page has the page color only.
- With Reduce Transparency or Increase Contrast, each level shows the plain page.

The number of cells is the rule. Text recognition is only a second check.

### D3. An interruption hides the screen, and the background locks

- An inactive moment installs the cover and does not lock. The open page stays.
- The background locks at once, when App Lock is on.
- An inactive moment of 60 seconds or more locks on the return.
- The end of a visit is a lock or a move to the background. Then a Mac action needs a new check.

### D4. A question that Vetro asked keeps the page sharp

These questions belong to Vetro: the payment sheet, the camera, the microphone, the local network, notifications and the check of a new privacy setting. During these questions, an inactive moment shows no cover. When the question ends, the cover comes in 1 second, and the 60 seconds start. The background covers and locks in each case. A silent check of the alerts in iCloud is no question.

The iPhone keyboard in a password field of the Mac also keeps the page sharp, because AutoFill makes Vetro inactive (ADR 0023). The 60 seconds count there.

For a Face ID check of one Mac action, ADR 0023 stays as it is. The person must see what they approve.

### D5. Face ID starts by itself, one time for each lock

A locked Vetro asks when it becomes active. When iOS interrupts this check, Vetro asks one more time. After that, or after a check with no match, a button waits for the person.

### D6. A lower level needs a fresh check, and an update never lowers a choice

A saved App Lock with the choice for one check each visit shows as Private. A person without App Lock keeps each other saved choice. App Lock can go on only after a match, so nobody locks themselves out.

> Amended 2027-01-01: A choice that asks less before actions on the Mac also needs a face or finger that each Pairing knows (ADR 0017). Each paired Mac must give `PairingBiometrics.same`, because one choice is for all Macs. After an update of iOS, Vetro first checks the token of each Pairing, so the same face passes. With no paired Mac, the check of the device is sufficient. The cover and App Lock keep the check of the device.

### D7. The passcode of the device opens Vetro after a missed check

After a check with no match, the card has a second button, Use Passcode. It takes the passcode that the iPhone or iPad already has. Vetro has no own code.

- The passcode opens Vetro only when Vetro asks one time for each visit, as in Private. With a check each time, as in Strict, only Face ID or Touch ID opens it.
- The passcode is no match for an action on the Mac. The first Approval, password or unlock after it still needs Face ID or Touch ID, as ADR 0017 says.
- A lower level still needs Face ID or Touch ID.

### D8. A lost connection keeps the place under the same blur

When a Session loses its connection, the last screen stays on the display with the cells of the privacy level. Strict shows the plain page. The person never sees an old picture as if it is live. The background, App Lock and each end of the tries delete the held picture.

## Domain and effects

Terms. Session

```domain
context Client
agg  AppLock @ apps/ClientApple/Security/FaceIDLockController.swift: FaceIDLockController
agg  PrivacyChoice @ apps/ClientApple/Security/PrivacyChoice.swift: PrivacyChoice
inv  PL1 AppLock: an inactive moment hides the screen and keeps the lock open, and the background locks
inv  PL2 AppLock: one lock starts at most one automatic prompt, and one more after an interruption by iOS
inv  PL3 PrivacyChoice: a cover has 24 cells or fewer on its short side, and 8 or fewer from 3 times zoom
inv  PL4 PrivacyChoice: no update and no level change lowers a saved choice without a fresh match
step frostCells : (CoverStrength, number) -> number
step levelOf : PrivacyChoice -> PrivacyLevel
law  L1 PL1 each scene order gives a cover before a snapshot and a lock in the background  check: tla ClientAppLock.AwayIsCoveredUnlessAPromptIsOpen
law  L2 PL2 no order of misses, calls and returns starts one more automatic prompt          check: tla ClientAppLock.AtMostOneAutomaticPromptForEachLock
law  L3 PL3 each strength and each zoom from 1 to 8 gives a count inside the limit          check: prop privacy-frost-cells
law  L4 PL4 each saved choice keeps or raises its protection after the update               check: prop privacy-choice-never-lowers
rung R4
```

## Consequences

- With Relaxed, the app switcher shows the colors and the layout of the last screen. It shows no readable name and no readable text. Private shows less, and Strict shows nothing.
- A person who holds the unlocked phone during a short interruption sees the open page again with no check.
- The encryption, the limits of ADR 0013 and ADR 0017 and the rules of Secure Input do not change.
- A person who knows the passcode of the device can open Vetro on Private and see the Mac. They cannot approve, fill a password or unlock the Mac with it.
- A person who loses the network for some seconds keeps the place. The colors of the last screen stay in memory during that time.
- After a match, the blur stays until the first new picture of the Mac, for 900 ms at most.

## Alternatives considered

- The live blur of iOS. Rejected because it keeps large text readable, and the app switcher shows it differently.
- App Lock on for each new person. Rejected by the owner, because the default must be easy and beautiful. iOS already locks the phone.
- A choice of minutes for the lock. Rejected because it is one more question, and the background is a clear limit.
- An own number code in Vetro. Rejected because it is one more thing to forget, a short code is easy to guess, and its reset would be the weak point. The device already has a passcode.
- Three separate controls with a line that names the sum. Rejected by the owner, who asked for one level.
