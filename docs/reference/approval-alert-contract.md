# Approval Alert Contract

This document gives the rules of an alert for a closed app (`#199`). The Mac needs an answer, and Vetro is not open on the phone.
`docs/adr/0020-one-approval-on-the-phone.md` and `docs/adr/0023-a-password-prompt-of-macos.md` hold the decisions. `docs/reference/b21-s1-alert-delay.md` holds the delay test.

## State

- The signed Host and the Release Client use the private database of `iCloud.uk.co.comonad.vetro`. The Mac and phone need the same Apple Account. Both switches start off.
- The production schema has one record type, `VetroApprovalAlert`. It stores `routingAddress` and `sealedAlert`. Each phone manages only its own subscriptions (`v2` prefix attaching notification category `vetro.mac.prompt` and cleaning up `v1` subscriptions).
- The Host needs the profile with the container. RC9 lacks this profile. Builds with no transport hide the settings and search results.
- On 28 December 2026 the owner tested a signed RC10 Host with the paired phone on its Home Screen and no open Session. The alert arrived. A tap opened Vetro. The owner chose Deny there and the Mac showed Denied.
- This test covered one request. The delay and delivery rates in `b21-s1-alert-delay.md` still need measurement.

## Record

- `ApprovalAlertSeal` makes one key for each Pairing from the keys that the two devices already have.
- The record holds a sealed ID and an end time, 25 bytes. It holds no name, no kind and no text.
- The sealed part has the same size each time and looks new each time. A changed record does not open.
- An address of 16 bytes tells the phone that a record is for it. The address is not a part of a key.
- The address stays the same for a Pairing. So the server can see how often that pair has a request, and nothing about it.

## Mac

- The owner turns alerts on in Settings, Approvals, or in the sheet of the coding agent. There, only Turn On keeps the choice. Alerts are off at first. The row names the switch on the phone, because both switches must be on.
- With an open Session, the Mac sends no remote alert.
- View-Only, a stop of sharing or a second request blocks the alert. The wait ends if the owner turns alerts off, removes a phone or stops control. The request stays closed when control returns.
- The Mac sends 5 alerts in 10 minutes at most. An alert that no server took does not count.
- Test Request in Settings says that the Mac sends an alert. It says that the alert is sent only after a server took it. When no server took one, it says so and names the connection of the Mac.
- With no Session, the Mac sends one record for each paired phone and waits 60 seconds. This covers coding-agent approvals, macOS permission and system dialogs (`MacPromptApproval`), and macOS password or Touch ID prompts. The first phone that connects gets the request or live prompt state in its Session.
- The request then has the rest of 140 seconds, and 120 at most. This fits in the 150 seconds of the coding agent.
- The Mac removes its records when a phone connected or the time ended. The request does not wait for that.
- A send must end in a few seconds, and a removal must not depend on its caller. The real transport must keep these two rules.
- After a quit of Vetro, a record can stay. The real transport deletes all of its old records at its next start.
- When no phone comes in time, the Mac asks nobody. A coding agent then asks at the Mac. Settings says that no phone connected in time. It gives the two things to check: the switch for alerts and the connection of the phone. The Mac sees only a connection, so it never says what the phone did.

## Phone

- The text of the alert is fixed: "A Mac needs your answer." It has no Mac name and no request.
- The notification registers the `vetro.mac.prompt` category with foreground `Allow`, `Don't Allow`, and `Show Mac` actions. `Allow` and `Don't Allow` require device unlock before opening Vetro. No approval or Mac action runs inside the notification extension. Only the encrypted Session carries the request and biometric decision.
- Tapping the alert or `Show Mac` opens Vetro and connects to the Mac of the record. App Lock comes first. The request or prompt banner then shows inside the Session.
- Tapping `Allow` opens Vetro and connects to the Mac. It shows the arriving approval card (requiring fresh `PairingBiometrics`) or starts biometric Mac password fill when ready.
- Tapping `Don't Allow` opens Vetro, connects to the Mac, and sends `.denied` as soon as the arriving approval request appears.
- A tap waits for App Lock and the list of Macs. If the phone cannot read the Keychain yet, it keeps only the sealed data, date, and action in memory. It tries to open the alert again with the keys of the current Pairings.
- The switch waits up to 10 seconds for Apple to register the phone for push notifications. If this fails or takes too long, the owner can try again. When the owner turns alerts off, Vetro cancels any pending tap and its end message.
- The clocks of the two devices can differ. The phone connects also after the end time of the record, up to 5 minutes later.
- If the Mac sends no request and no active prompt within 3 seconds after connection, a banner says the request is over. A tap that did not connect in time says nothing later.
- The phone never waits for the alert service before it connects.
- Settings, Alerts From Your Macs has the switch, and it keeps its position. A new Pairing gets alerts too.
- With the switch on, the page names the step on the Mac. After the first alert it says that an alert arrived (`ClientAlerts.hasArrived`). The step stays on the page, because the phone cannot see the switch of a Mac.
- After the first request that the person approved or denied, the first screen offers alerts one time (`WorkspaceStore.offersAlerts`). On an iPad the offer is on the page of the Mac. Only a tap on Turn On Alerts asks iOS. Not Now ends the offer for good.
- The empty Notifications page has one row that opens the switch.
- With notifications off, the switch stays off, says where to turn them on, and can ask again.

## The list of notifications

- Each device keeps up to 100 entries. The phone keeps the public key of the Mac with each entry. It keeps no name and no text of a request.
- A row shows what occurred, the Mac, the time and the length of a Session. The list on the Mac shows the phone in place of the Mac.
- The start and the end of one Session are one row. An alert, its request and its end are one row. A late alert does not open a finished request again.
- The section Waiting for You holds each alert before its end time, and each open question of the Session. An open request shows in its own strip above the list, and not in the list too.
- A question that ended with no known answer says so. It does not say that nobody answered.
- A tap on a row that waits connects to its Mac, after App Lock. It sends no answer. A tap on each other row opens the details of its Mac. On the first screen of an iPad it selects the Mac in the sidebar.
- Remove Mac deletes the entries of that Mac, and the entries of older versions with no Mac. The entries of other Macs stay.
- On the Mac, a row opens nothing. The Mac also has no section for a wait, because its requests wait on the phone.

## Acceptance criteria

- Given a record, then only the phone of its Pairing opens it, and it has nothing to read [criterion:ALERT-1].
- Given no Session and alerts on, then a phone that connects in 60 seconds gets the request [criterion:ALERT-2].
- Given an open Session, alerts off or no transport, then the Mac sends 0 alerts [criterion:ALERT-3].
- Given a tap on an alert or its `Allow` or `Don't Allow` action, then the phone connects only to its Mac [criterion:ALERT-4].
- Given a build with no alerts, then both apps say nothing about them. Given no iCloud account, then both settings say why [criterion:ALERT-5].
- Given the list of notifications, then each row names its Mac, one Session or request has 1 row, and a tap answers nothing [criterion:ALERT-6].
- Given a request that the person answered, then the phone offers alerts at most 1 time, and only a tap asks iOS [criterion:ALERT-7].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| ALERT-1 | `alert-seal`, `alert-key`, `alert-record`, `alert-wire` | `Tests/NetworkAdaptersTests/ApprovalAlertSealTests.swift` |
| ALERT-2 | `host-alert-connect`, `host-alert-slow` | `apps/HostMacTests/HostApprovalTests.swift`, `apps/HostMacTests/HostMacPromptApprovalTests.swift` |
| ALERT-3 | `host-alert-off`, `host-alert-session`, `host-alert-limits`, `host-alert-no-server`, `host-alert-test-line` | `apps/HostMacTests/HostApprovalTests.swift` |
| ALERT-4 | `client-alert-open`, `client-alert-lock`, `client-alert-over`, `client-alert-forgotten` | `apps/ClientAppleTests/ClientAlertTests.swift`, `apps/ClientAppleTests/ClientPromptNotificationTests.swift` |
| ALERT-5 | `host-alert-no-row` | `apps/HostMacTests/HostAlertRowTests.swift` |
| ALERT-7 | `alert-offer-moment`, `alert-offer-closed`, `alert-offer-no-build`, `alert-offer-ipad`, `alert-page-step` | `apps/ClientAppleTests/AlertOfferTests.swift` |
| ALERT-5 | `client-alert-no-row`, `client-alert-switch`, `client-alert-kept`, `client-alert-slow` | `apps/ClientAppleTests/ClientAlertTests.swift` |
| ALERT-6 | `history-rows`, `history-row-words`, `history-old-entries`, `history-forget-mac` | `apps/ClientAppleTests/HistoryRowTests.swift` |
| ALERT-6 | `history-names-its-mac`, `history-late-end`, `history-tap`, `history-tap-locked`, `history-tap-alert` | `apps/ClientAppleTests/ClientHistoryTests.swift` |
| ALERT-6 | `history-opens-details` | `apps/ClientAppleUITests/AnswerPanelUITests.swift` |
| ALERT-6 | `approval-open-ids` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |

## Formal model

`formal/ApprovalAlert.tla` has one request, a phone that connects late or never, and a clock. It has these rules:

- The Mac asks only a phone that connected in time.
- The Mac asks one time at most.
- Each record goes away.
- Each request ends.
