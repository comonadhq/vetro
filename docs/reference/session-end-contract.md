# Why a Session stops, and what to do next

This contract gives the facts of issue #238. The Client names the reason when the Mac takes no input, and when a Session ends.
`docs/reference/b20-s1-screen-models-contract.md` holds the reasons that stop input.

## A locked Mac

- `LockedMacStep` holds the next step for a locked Mac (`apps/ClientApple/UI/InputBlockBannerView.swift`).
- An iPhone with Remote Unlock shows Unlock. With Remote Unlock off, the step names the setting on the Mac. With no saved password, it says to set up Remote Unlock again there.
- During View-Only, and with an older Host, the step says to unlock the Mac at the Mac.
- An iPad says that the unlock needs an iPhone.
- The Mac app calls the setting Remote Unlock, as the Client does.

## Acceptance criteria

- Given a locked Mac, then the Client names Unlock, the setting on the Mac or the need for an iPhone [criterion:END-LOCK-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| END-LOCK-1 | `client-locked-step`, `client-locked-words` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
