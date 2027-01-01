# 0017. An iPhone unlocks a Mac only with the biometrics of the Pairing

Status: Accepted
Date: 2026-12-24
Ticket: #215
Supersedes: none
Amends: 0013
Amended by: 0020

## Context

ADR 0013 lets an iPhone unlock a Mac after a fresh Face ID or Touch ID match. A person who has the iPhone and its passcode can add their own face or finger in Settings. That person then passes the match and unlocks the Mac.

`LAContext.h` and `LADomainState.h` in the iOS 27 SDK give these rules:

- `domainState.biometry.stateHash` changes when a face or a finger is added or removed.
- The value is available only after `canEvaluatePolicy` or `evaluatePolicy` passes for a biometric policy.
- The value can also change in a major update of iOS, with the same faces and fingers.

## Decisions

### D1. Each Pairing saves the biometric state of the iPhone

The Client reads the state hash at each Pairing and saves it in the record of that Mac in the Keychain. The hash never leaves the iPhone.

### D2. A different state asks for no unlock

Before each unlock request, the Client compares the present state with the saved state. When they differ, it sends no request and shows no Face ID prompt. A record with no saved state counts as different. The Client then says to pair the Mac again.

### D3. Only a new Pairing accepts a new face or finger

A new Pairing needs the code that the Mac shows, so the person must reach an unlocked Mac. The iPhone passcode is not enough, because the threat is a person who knows it.

> Amended 2026-12-31: Each new Pairing creates one Keychain item per Mac with `SecAccessControl` `.biometryCurrentSet` and `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. The record stores `PairedHostRecord.biometricBinding` as `.currentSetToken`. The Secure Enclave keeps that item valid across app updates and iOS updates when the enrolled faces and fingers stay the same. When a Session opens for a record with a legacy `biometricState` hash that matches the current hash, the Client creates the `.currentSetToken` item and clears the legacy hash. A cleared hash prevents a later migration after a real biometric change. When a token is absent or no longer valid, the Client can send a `biometricReconfirm` request (`ControlMessage` tag 113, `ProtocolFeatureSet` bit 48) on an open Session. Before the Host shows the local confirmation panel on the unlocked Mac, the Host pauses all remote input and lifts held keys. Only a local Allow click on the Mac returns `.approved`, so the Client creates a new `.currentSetToken` item without a new Pairing.
>
> `SessionBiometricTrust` keeps the `PairingBiometrics == .same` gate active across every `MacActionBiometricPolicy` (`oncePerSession`, `off`, `everyAction`) before each Mac unlock, password fill, approval, Ask step, or window button check. Enrolling a new face or finger invalidates `.currentSetToken` and blocks those actions. The Client then shows Confirm on Mac even after App Lock unlocks Vetro or when `off` skips repeated prompts.
>
> Amended 2026-12-31 (delta audit): `.currentSetToken(stateHash:)` also saves the biometric state hash so a changed hash forces `.needsTokenVerification` under every `MacActionBiometricPolicy` (including `off`), deletes an invalidated token on `.biometricsChanged`, and refreshes the hash only after a live token check passes on an OS update. Failed biometric token enrollment during re-pairing deletes any prior token. On the Host, `biometricReconfirm` serializes preparation (`preparingBiometricReconfirmRequestID`), honors cancellations during preparation, rechecks Mac unlock after Keychain lookup, and blocks all remote control channels (input, clipboard, files, care, updates, power, microphone, virtual display, and automation) through `isRemoteControlBlocked` while the confirmation panel is open.
>
> Amended 2027-01-01: Allow in this panel needs a hand on the Mac (`DesktopHand`). The Host refuses a click that a program sent, the question stays open, and the panel says so. The same rule holds for the approval of a new Pairing in Pair Device and in the menu bar. A press by VoiceOver or Switch Control counts as a hand. Not Now and Deny stay free.

## Domain and effects

Terms. Host, Client, Pairing, Session

```domain
context Client
agg  PairedMac @ apps/ClientApple/Security/ClientKeychainStore.swift: PairedHostRecord
inv  UB1 PairedMac: an iPhone with a different biometric state sends no unlock request
cap  BiometricStatePort [env] @ apps/ClientApple/Security/MacUnlockBiometricAuthenticator.swift: biometricState(read)
law  L1 UB1 a changed or absent saved state gives 0 requests and 0 prompts   check: prop unlock-pairing-biometrics
```

## Consequences

- After a new face or finger, the owner pairs each Mac again before the next unlock. All other functions continue.
- A Pairing from before this change needs one new Pairing before the next unlock.
- A major update of iOS can ask for a new Pairing with no change of faces.
- App Lock accepts each face or finger of the iPhone, as before. It hides the picture and does not unlock the Mac.

## Alternatives considered

- Save the state at the first unlock. Rejected because the first unlock can come from the person who added the face.
- Ask for the iPhone passcode to accept a new face. Rejected because that person knows the passcode.
- Keep a Keychain item with `biometryCurrentSet`. Rejected because it gives the same answer with one more prompt path, and a test cannot change the enrolled faces.
