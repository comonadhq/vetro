# B21/S1 Alert Delay Test

This document gives the test for the delay of an alert with no hosted service (`#199`).
The plan in `docs/plans/vetro-v1/B21.md` holds the decision D3. A sealed CloudKit record is the transport when the test passes.

## State

One real alert reached a paired phone from a signed RC10 Host. The owner opened it and denied the test request in Vetro. The Mac showed Denied. See `approval-alert-contract.md` for that check.

The timed runs below still need a separate test container and a phone with the test app. The single request gives no delivery rate or delay.

## Parts

- `scripts/alert-delay` has two small apps and one extension. They are not a part of Vetro, and no release holds them.
- `AlertDelaySender` runs on the Mac. It writes 50 records with a pause of 20 to 60 seconds.
- `AlertDelayReceiver` runs on the iPhone. It makes the subscription and shows the times.
- `AlertDelayReceiverAlert` is the extension. iOS starts it when an alert comes, also with a closed app. It writes the time of the arrival.
- The record has 53 random bytes in place of a real alert. It also has the ID of the run with a number, the condition and the time of the send. An alert can carry 3 fields at most, so the run and the number are one field.
- The iPhone shows each run in its own part and counts each number one time. So a lost alert always shows.

## Steps

1. Sign in to iCloud with the same Apple Account on the Mac and the iPhone.
2. Set the clock of both devices to automatic.
3. Run `xcodegen generate --spec scripts/alert-delay/project.yml --project scripts/alert-delay`.
4. Open `scripts/alert-delay/AlertDelay.xcodeproj` in Xcode. Select the team for each target. Xcode makes the container `iCloud.uk.co.comonad.vetro.alertdelay`. Apple lets nobody delete or rename a container, so ask the owner of the account first.
5. Run `AlertDelayReceiver` on the iPhone. Tap Start and allow the notifications.
6. Run `AlertDelaySender` on the Mac. Select the condition of this run. The first one is `wifi`.
7. Close the app on the iPhone. Lock the iPhone and put it down.
8. Click Send 50 Alerts on the Mac. The run takes approximately 35 minutes.
9. Open the app on the iPhone. Write its numbers in the table below.
10. Do steps 6 to 9 again with cellular data only, with a Focus on, and with Low Power Mode.
11. Tap Delete the Times on the iPhone. Delete the records of type `DelayProbe` and the subscription `delay-probe` in the CloudKit Console.
12. Delete both apps. The empty container stays. Do not use it for the real transport.

When the first record gives an error about its type, the development environment of the container makes the type with that record. Start the run again. It gets a new ID.

## Result

| Condition | Alerts of 50 | Median | p95 | Slowest |
|---|---|---|---|---|
| Wi-Fi | not run | not run | not run | not run |
| Cellular | not run | not run | not run | not run |
| Focus | not run | not run | not run | not run |
| Low Power Mode | not run | not run | not run | not run |

## Rule for the decision

- The test passes when 50 of 50 alerts arrive on Wi-Fi and on cellular, and the p95 is 10 seconds or less.
- When it fails, `B21` D3 selects a sealed push forwarder.
- The Focus row holds only the time of the delivery. A Focus can hide a normal alert, so look if the alert lit the locked screen, and write it down.
- The clocks of the two devices can differ by about 0.1 seconds. The table does not correct this.

## Dialogs that the Mac sees

`B21/S1` also asks which dialogs the Mac can see.

| Dialog | What the Mac sees |
|---|---|
| A question of a normal app | The window, its text and its buttons (`follow-job-contract.md`) |
| A password prompt of macOS | Secure Input is on. `#200` has the details |
| A permission prompt of macOS | A window of a system app. Vetro gives only Open |
