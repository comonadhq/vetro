# B16/S1 Client Energy Measurement Method

This document defines the fixed method for Client energy measurement in `B16/S1` and issue `#62`.
It follows `B16 D1`, which requires a baseline measurement before targets or code.
It also follows `B16 D17` with 1 iPhone on the local network, 2 runs of 60 minutes, battery percent, and a power trace.
The Client UI adds 0 energy figures or battery readouts (`D17`).
The owner runs this method unchanged for both Step 2 (baseline before Step 4) and Step 8 (after measurement).

## Acceptance criterion

- [criterion:ENERGY-METHOD-1] `docs/reference/b16-s1-energy-method.md` contains all 8 required field lines (`Device.`, `iOS.`, `Transport.`, `Duration.`, `Brightness.`, `Host content.`, `Build.`, and `Readout.`). It defines 2 physical iPhone 60-minute local-network runs (active control, and 30 minutes under the privacy lock with the screen on). It adds 0 energy figures to the Client UI and sets 0 numeric targets before Step 2 attaches the baseline to `#62`.

## Fixed setup

Keep `Device`, `iOS`, `Transport`, `Duration`, `Brightness`, `Host content`, and `Readout` identical between Step 2 and Step 8.
Change only `Build` from the pre-Step-4 build (Step 2) to the post-Step-7 build (Step 8).

Device. One physical iPhone (same unit for both baseline and after runs). Charge above 80% and unplug power. Turn Low Power Mode off and set Auto-Lock to Never.

iOS. Exact iOS version and build number from iPhone Settings, General, About. Keep the same iOS release across baseline and after runs.

Transport. Local network Direct QUIC on the same 5 GHz Wi-Fi network. Turn Airplane Mode on with Wi-Fi on, turn Bluetooth off, and keep Remote access (Tailscale) off.

Duration. 60 minutes for each of the 2 runs, timed from Session connected to Session disconnected. Run 1 is active control. Run 2 keeps 30 minutes under the privacy lock with the screen on.

Brightness. Manual display brightness locked at 50% on the iPhone slider. Turn Auto-Brightness off, turn True Tone off, turn Night Shift off, and keep Light or Dark appearance fixed.

Host content. One paired Mac on the same Wi-Fi with signed Vetro for Mac, display awake, and Host audio off. Run one repeatable 60-minute workload with window motion, text scroll, and key entry bursts.

Build. Step 2 uses the latest TestFlight or Release build from `main` before `B16/S1` Step 4 merges. Step 8 uses the matching TestFlight or Release build after `B16/S1` Steps 4 to 7 merge. Record the marketing version, build number, and git commit SHA for both apps.

Readout. Record start and end battery percent from iPhone Settings, Battery, plus an untethered 60-minute Power Profiler trace. In Settings, Developer, Performance Trace, choose Power Profiler mode and enable Vetro. Start and stop the trace from Control Center, or target Vetro in wireless Xcode Instruments. Inspect Display, GPU, Network, and CPU power impact in Instruments. Do not plug USB or MagSafe power into the iPhone during a run.

## Runs

Do not plug the iPhone into USB or MagSafe power during either run.
Between Run 1 and Run 2, let the iPhone rest at room temperature for 5 minutes.
Then recharge it to the same start battery percent before Run 2.

### Run 1: Active control (60 minutes, screen on)

1. Apply every setting from the Fixed setup section above before the Session starts.
2. Record the start battery percent from Settings, Battery.
3. In Settings, Developer, Performance Trace, choose Power Profiler mode and enable Vetro (or target Vetro in wireless Xcode Instruments).
4. Start the trace from Control Center.
5. Open Vetro and connect to the paired Mac over Local Network Direct QUIC.
6. Start a 60-minute timer.
7. Keep the Session in the foreground with the screen on and unlocked for all 60 minutes.
8. Drive the Mac against the fixed Host workload with pointer moves, trackpad scroll, and short text entry every 2 minutes.
9. Make sure the Mac picture updates and input arrives throughout the run (`B16 D3`).
10. At minute 60, disconnect the Session.
11. Stop the trace from Control Center.
12. Record the end battery percent.

### Run 2: Privacy lock (60 minutes, screen on, 30 minutes locked)

1. Turn on Face ID Lock (or Touch ID Lock) in Vetro Settings, Security before the Session starts.
2. Recharge the iPhone to the same start battery percent as Run 1, then unplug power.
3. Make sure all fixed setup settings match Run 1.
4. Make sure Vetro is enabled in Performance Trace (Power Profiler mode) and start the trace from Control Center.
5. Connect over Local Network Direct QUIC against the same Host workload and start a 60-minute timer.
6. Run active foreground control for minutes 0 to 15.
7. At minute 15, open the App Switcher briefly and return to Vetro without biometric unlock.
8. Leave the Vetro lock screen (`FaceIDLockController`) visible so the display stays on and the Session stays connected.
9. Keep the iPhone untouched on the lock screen with the display on for 30 minutes (minutes 15 to 45).
10. At minute 45, unlock with Face ID or Touch ID.
11. Run active foreground control for minutes 45 to 60, and make sure the picture resumes and input arrives.
12. At minute 60, disconnect the Session, stop the trace from Control Center, and record the end battery percent.

## Baseline behavior notes

- Today (`main` before Step 4), `WorkspaceStore.renderVideoPacket` (`apps/ClientApple/State/WorkspaceStore+Policy.swift`) reads `faceIDLockController.shouldBlockVideoFrames` and returns before decode while the privacy lock is up.
- Network receive, `Noise_IKpsk2` decryption, and Host capture, encode, and send still run under the privacy lock because `ControlMessage` has no pause message yet.
- With Face ID Lock off in the background, `HardwareVideoRenderer` keeps `lastSequence`, so a later delta frame requests a keyframe until iOS suspends the app.
- Pure packages (`CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore`) import 0 UIKit or OS energy APIs (ADR 0003 D1).

## Hard stop before targets and code

Under `B16 D1` and issue `#62`:

- Do not set numeric battery targets (`B16/S1` Step 3) before Step 2 attaches both physical iPhone runs to `#62`.
- Do not merge video pause code (`B16/S1` Step 4 to Step 6) before Step 3 records targets on `#62`.
- Step 3 records `Target. Active control:`, `Target. Lock:`, and `Split.` (display, GPU, network, and CPU) from the Step 2 Power Profiler traces.

## Baseline record template for issue #62

Post one comment on issue `#62` with the completed fields below.
Attach or link the exported power trace files for both runs.

```text
B16/S1 Step 2 Baseline Record

- Device: <iPhone model>
- iOS: <iOS version and build>
- Transport: Local Network Direct QUIC (5 GHz Wi-Fi, Airplane Mode + Wi-Fi, Bluetooth off, Tailscale off)
- Duration: 60 min active control; 60 min lock run (15 min active, 30 min privacy lock screen on, 15 min active)
- Brightness: 50% manual (Auto-Brightness off, True Tone off, Night Shift off, appearance: <Light/Dark>)
- Host content: <Mac model, macOS version, repeatable workload description, Host audio off>
- Build: Vetro <version> (<build>, <sha>) / Vetro for Mac <version> (<build>, <sha>)
- Readout: Settings Battery % + Power Profiler trace (Settings > Developer > Performance Trace in Power Profiler mode)

Run 1 (Active control, 60 min, screen on):
- Start battery: <xx>%
- End battery: <yy>%
- Net drop: <zz>%
- Picture updates and input active: <yes/no>
- Power Profiler summary (display, GPU, network, CPU): <values + attached trace>

Run 2 (Privacy lock, 60 min, screen on, 30 min locked):
- Start battery: <xx>%
- End battery: <yy>%
- Net drop: <zz>%
- Session stayed connected during 30 min lock and resumed after Face ID: <yes/no>
- Power Profiler summary (display, GPU, network, CPU): <values + attached trace>
```

After posting the record on `#62`, run the Step 2 checkpoint command:

```sh
astack session checkpoint docs/plans/vetro-v1/B16.md B16/S1 --steps 2 --summary baseline.md --proof baseline.log
```
