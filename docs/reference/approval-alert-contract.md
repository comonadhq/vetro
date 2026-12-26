# Approval Alert Contract

This document gives the rules of an alert for a closed app (`#199`). The Mac needs an answer, and Vetro is not open on the phone.
`docs/adr/0020-one-approval-on-the-phone.md` holds the decisions. `docs/reference/b21-s1-alert-delay.md` holds the delay test.

## State

- The record, the flow on the Mac, the flow on the phone and the settings are ready.
- The transport is a port (`ApprovalAlertSending` and `ApprovalAlertReceiving`). The apps use `NoAlertSender` and `NoAlertReceiver` today.
- So this version sends no alert. Both apps have no row, no search result and no text for alerts. A request works in an open Session as before.
- When a build has a transport, the row and its search result come by themselves.
- The real transport needs an iCloud container and the result of the delay test.

## Record

- `ApprovalAlertSeal` makes one key for each Pairing from the keys that the two devices already have.
- The record holds a sealed ID and an end time, 25 bytes. It holds no name, no kind and no text.
- The sealed part has the same size each time and looks new each time. A changed record does not open.
- An address of 16 bytes tells the phone that a record is for it. The address is not a part of a key.
- The address stays the same for a Pairing. So the server can see how often that pair has a request, and nothing about it.

## Mac

- The owner turns alerts on in Settings, Approvals. They are off at first.
- With an open Session, the Mac sends no alert.
- View-Only, a stopped sharing and another request that waits also stop the alert. The Mac sends 5 alerts in 10 minutes at most. An alert that no server took does not count.
- With no Session, the Mac sends one record for each paired phone and waits 60 seconds. The first phone that connects gets the request of ADR 0020.
- The request then has the rest of 140 seconds, and 120 at most. This fits in the 150 seconds of the coding agent.
- The Mac removes its records when a phone connected or the time ended. The request does not wait for that.
- A send must end in a few seconds, and a removal must not depend on its caller. The real transport must keep these two rules.
- After a quit of Vetro, a record can stay. The real transport deletes all of its old records at its next start.
- When no phone comes in time, the Mac asks nobody. A coding agent then asks at the Mac.

## Phone

- The text of the alert is fixed: "A Mac needs your answer." It has no Mac name and no request.
- The alert has no Approve and no Deny. An approval needs Face ID, and each answer needs a Session. A button of an alert gives neither.
- A tap opens Vetro and connects to the Mac of the record. App Lock comes first. The request then shows as each request does.
- The tap waits for the end of App Lock and for the list of the Macs.
- The clocks of the two devices can differ. The phone connects also after the end time of the record, up to 5 minutes later.
- When the Mac sends no request in 3 seconds after the connection, a message on the Mac picture says that the request is over. A tap that did not connect in time says nothing later.
- The phone never waits for the alert service before it connects.
- Settings, Security has the switch, and it keeps its position. A new Pairing gets alerts too.
- With notifications off, the switch stays off, says where to turn them on, and can ask again.

## Acceptance criteria

- Given a record, then only the phone of its Pairing opens it, and it has nothing to read [criterion:ALERT-1].
- Given no Session and alerts on, then a phone that connects in 60 seconds gets the request [criterion:ALERT-2].
- Given an open Session, alerts off or no transport, then the Mac sends 0 alerts [criterion:ALERT-3].
- Given a tap on an alert, then the phone connects to its Mac and to no other [criterion:ALERT-4].
- Given a build with no alerts, then both apps say nothing about them. Given no iCloud account, then both settings say why [criterion:ALERT-5].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| ALERT-1 | `alert-seal`, `alert-key`, `alert-record`, `alert-wire` | `Tests/NetworkAdaptersTests/ApprovalAlertSealTests.swift` |
| ALERT-2 | `host-alert-connect`, `host-alert-slow` | `apps/HostMacTests/HostApprovalTests.swift` |
| ALERT-3 | `host-alert-off`, `host-alert-session`, `host-alert-limits`, `host-alert-no-server` | `apps/HostMacTests/HostApprovalTests.swift` |
| ALERT-4 | `client-alert-open`, `client-alert-lock`, `client-alert-over`, `client-alert-forgotten` | `apps/ClientAppleTests/ClientAlertTests.swift` |
| ALERT-5 | `host-alert-no-row` | `apps/HostMacTests/HostAlertRowTests.swift` |
| ALERT-5 | `client-alert-no-row`, `client-alert-switch`, `client-alert-kept`, `client-alert-slow` | `apps/ClientAppleTests/ClientAlertTests.swift` |

## Formal model

`formal/ApprovalAlert.tla` has one request, a phone that connects late or never, and a clock. It has these rules:

- The Mac asks only a phone that connected in time.
- The Mac asks one time at most.
- Each record goes away.
- Each request ends.
