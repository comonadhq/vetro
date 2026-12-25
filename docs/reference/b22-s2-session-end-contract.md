# B22/S2 Session End Contract

This document gives the rules for the choice When a Session Ends in Vetro for Mac (`#168`).
`docs/reference/b14-s1-power-resources-contract.md` holds Lock and Sleep from the phone.

## The choice

- Settings, General has When a Session Ends with three values: Do Nothing, Lock the Mac and Sleep the Mac (`apps/HostMac/UI/Settings/SessionEndSection.swift`).
- Do Nothing is the value of a new Mac and of an unknown saved value.
- Sleep the Mac also locks the Mac first, so a password is necessary after the wake.

## Sleep from the phone

- Sleep from the phone locks the Mac first, with each choice, because the person is not at the Mac. This is true for Sleep in a Session, and for Sleep from the widget, Siri and Control Center.
- The Mac waits until macOS reports the lock (`waitForLockedScreen` in `apps/HostMac/State/HostSessionController+Power.swift`). This takes 1 second at most, and the phone waits 5 seconds for its answer.
- When the Mac does not lock in time, it stays awake, and the phone gets the answer `failed`.
- A Mac that is locked already sleeps at once. An unlock between the lock and the sleep stops the sleep.

## The wait

- The wait starts when a Session ends, and it takes 60 seconds (`apps/HostMac/State/HostSessionController+SessionEnd.swift`).
- It starts after End Session on the phone, after a lost connection, after a revoke and after the end of a tunnel.
- A revoke of the last device stops the sharing, so no wait starts then.
- It also starts when the phone puts the Mac to sleep. The wait counts only the time when the Mac is awake.
- When the Mac slept in the wait, Sleep the Mac first only locks. The sleep follows after 60 more seconds with no sleep in them. So a phone has time to connect after a wake.
- When a person or macOS puts the Mac to sleep in the wait, the Mac locks at once (`lockBeforeSystemSleep`). This is also true for a sleep that ends an open Session, and a phone that stopped to read does not delay the lock. macOS gives Vetro 2 seconds before the sleep.
- With Sleep the Mac, the wait goes on after this wake. It also goes on when the Mac did not lock before the sleep.
- The Mac does not go to sleep by itself in the wait, because Vetro holds it awake until the action (`HostSessionHold`).
- It does not start when the owner stops the sharing at the Mac.
- An update that starts Vetro for Mac again ends the wait, because the sharing stops first.
- A new Session stops the wait. A phone that connects but starts no Session stops it only until this connection ends. Then the 60 seconds start again. This is also true for a connection that replaces an open Session or comes in the middle of the lock.
- An unlock of the screen with no open Session stops the wait, because a person is at the Mac. The log then has `skipped_mac_in_use`.
- An unlock from the phone does not stop the wait, also when its Session ends before macOS reports the unlock. After Vetro typed the password, each unlock counts as one from the phone until the screen locks again (`isOpenedByPhone` in `apps/HostMac/Security/HostBiometricUnlockCoordinator.swift`).
- A change to Do Nothing and Stop Sharing stop the wait.

## The checks

At the end of the wait, the Mac looks at these points in this order:

| State | Result |
|---|---|
| A Session is open, or the sharing is off | Nothing, and no entry |
| A different user is on the screen of the Mac | Nothing |
| The Mac is locked and the choice is Lock the Mac | Nothing |
| A person used the keyboard, the mouse or the trackpad in the last 30 seconds | Nothing |
| All other states | The Mac locks. With Sleep the Mac, it then sleeps |

- When the Mac goes to sleep, an input in the last 30 seconds does not stop the lock, because nobody uses a Mac that sleeps.
- The Host sends no input after the end of a Session. So an input in the last 30 seconds comes from a person at the Mac or from a different app.
- The Mac sleeps only after macOS reports the lock. When the lock fails, the Mac stays awake.
- A connection between the lock and the sleep stops the sleep.

## The log

- Each run of the checks writes one entry to the audit log. A Mac that is locked already and waits for its sleep writes no second one. The entry has the device, its key fingerprint, the time and the result. It has no secret.
- The actions are `session_end_lock` and `session_end_sleep`.
- The results are `done`, `locked_sleep_later`, `already_locked`, `skipped_mac_in_use`, `skipped_other_user`, `stopped`, `lock_failed` and `locked_sleep_failed`.

## Limits

- When Vetro for Mac stops during the wait, the Mac does not lock.
- When a different tool forbids sleep, the Mac stays awake with a locked screen, and the log says `locked_sleep_failed`.
- A tool that reports user activity to macOS, for example `caffeinate -u`, looks like a person at the Mac.
- Nobody saw the lock and the sleep on a real Mac with this code yet. The walk below needs a person.

## Acceptance criteria

- Given Lock the Mac, when a Session ends, then the Mac locks after 60 seconds [criterion:END-1].
- Given Sleep the Mac, then the Mac locks first, and it sleeps only after the lock [criterion:END-2].
- Given a new Session in the wait, then 0 locks occur. Given a connection with no Session, also one that replaces a Session, then the wait starts again [criterion:END-3].
- Given input at the Mac in the last 30 seconds, then the Mac takes 0 actions [criterion:END-4].
- Given Do Nothing, Stop Sharing or a revoke of the last device, then no wait starts [criterion:END-5].
- Given an action, then the audit log has the device, the time and the result, and 0 secrets [criterion:END-6].
- Given a restart of Vetro for Mac, then the choice stays [criterion:END-7].
- Given Sleep the Mac and a sleep in the wait, then the wait goes on after the wake. A phone has 60 seconds to connect before the next sleep [criterion:END-8].
- Given the wait, then the Mac does not go to sleep by itself, and the hold ends with the action [criterion:END-9].
- Given Sleep from the phone and each choice, then the Mac locks first, and it sleeps only after macOS reports the lock. With no lock, it stays awake, and the phone gets a failure [criterion:END-10].
- Given a sleep that a person or macOS starts in the wait or in a Session, then the Mac locks before it sleeps. With no lock in time, the wait goes on after the wake [criterion:END-11].
- Given an unlock in the wait with no open Session, then the Mac takes 0 actions. The log has one skipped entry. An unlock from the phone keeps the wait [criterion:END-12].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| END-1 | `session-end-lock` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-2 | `session-end-sleep` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-3 | `session-end-return`, `session-end-half-open`, `session-end-replaced`, `session-end-lock-stopped` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-4 | `session-end-in-use` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-5 | `session-end-nothing`, `session-end-last-device` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-6 | `session-end-lock` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-7 | `session-end-setting` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-8 | `session-end-phone-sleep`, `session-end-woken`, `session-end-awake` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-9 | `session-end-hold` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| END-10 | `phone-sleep-locks-first`, `phone-sleep-no-lock`, `phone-sleep-locked-mac`, `phone-sleep-unlocked-again` | `apps/HostMacTests/HostSleepLockTests.swift` |
| END-11 | `session-end-sleep-notice`, `session-end-notice-stalled`, `session-end-notice-no-lock` | `apps/HostMacTests/HostSleepInTheWaitTests.swift` |
| END-12 | `session-end-unlock`, `session-end-phone-unlock` | `apps/HostMacTests/HostUnlockInTheWaitTests.swift` |

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Select Lock the Mac. End the Session on the phone, and do not touch the Mac. | The Mac locks after approximately 60 seconds. |
| 2 | Do step 1 again, and connect again after 30 seconds. | The Mac does not lock. |
| 3 | Do step 1 again, and move the trackpad after 45 seconds. | The Mac does not lock, and the log has `skipped_mac_in_use`. |
| 4 | Select Sleep the Mac, and end the Session. Then wake the Mac. | The Mac asks for the password. |
| 5 | Select Sleep the Mac. Use Sleep on the phone, wait 5 minutes, then wake the Mac from the phone and connect. | The Session starts, and the Mac does not go back to sleep first. |
| 6 | Select Do Nothing. Use Sleep on the phone, then wake the Mac. Do it again with Sleep of the widget. | The Mac asks for the password each time. |
| 7 | Select Lock the Mac. End the Session, close the lid after 10 seconds, and open it after 1 minute. | The Mac asks for the password. |
| 8 | Select Lock the Mac. Lock the Mac from the phone, and end the Session. Unlock the Mac after 15 seconds and do not touch it for 2 minutes. | The Mac does not lock. |

## Formal model

`formal/AfterSession.tla` has one Mac, one phone and a wait of two steps.
It has these rules:

- The Mac never locks or sleeps while a Session is open.
- The Mac never sleeps with an open screen.
- The Mac starts no action while a person uses it.
- After a sleep in the wait, the Mac does not sleep again before one full wait.
- After a Session ended, the wait goes on until a Session starts or the checks run. A silent connection, a sleep and a stopped lock do not cancel it.
