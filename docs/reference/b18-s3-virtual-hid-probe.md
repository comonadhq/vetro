# B18/S3 Apple Virtual HID Grant, Function Map and Probe

This document tells how the Host uses `com.apple.developer.hid.virtual.device`, which functions it can add, and which rows the probe must measure.
The plan in `docs/plans/vetro-v1/B18.md` holds the decisions and open questions.

## State of the probe

- Nobody ran the 12 rows. Version 1.0 does not wait for them.
- ADR 0023 selected the virtual keyboard for the password prompts of macOS on 30 December 2026. So the product itself types there, and a person must look at the product.
- Row R1 of `first-day-device-walk.md` has the password prompt and the locked window of a password manager. Row H2 has the Lock Screen. Both rows use a second keyboard layout, and both stop the release.
- The probe stays ready for a later function, for example the Globe key.

## Paired upgrade on 28 December 2026

HID-UPDATE-1 passed. The phone connected to public RC9 on a separate Mac mini with System Integrity Protection on. A local Developer ID build of RC10 (10000510) replaced RC9 at the same path. The test kept a verified backup of RC9.

The RC10 app passed signature, profile, Gatekeeper and stapled ticket checks. It ran for more than 5 seconds. The owner saw the live screen through the existing Pairing. The update needed no new code and no new macOS access prompt.

The repository now records `HID_UPDATE_1_PASSED=true`. The test used a local certificate on the same team. A public release still needs its own certificate, profile check and launch check.

## Gamepad check on 28 December 2026

On macOS 27.3 a local Developer ID test app used the Host profile and the gamepad code of the Host. A separate app used `IOHIDManager` to watch only the Vetro controller. It saw the device, 21 input elements, one report of 13 bytes and then the removal of the device. The report held ID 1 and 12 zero bytes. No button, stick or key moved.

The second app saw no new `GCController`. This check covers raw HID only. The full probe below, including its positive control, still needs a separate run.

## How it works

1. The Host asks macOS to create a virtual keyboard, mouse or gamepad from a report descriptor.
2. macOS examines the entitlement and the Accessibility grant of the user. When one is absent, macOS returns no device.
3. The Host sends input reports. macOS handles them on the same path as a USB device, below the window server.
4. The Host sends an all-zero report and closes the device. When the Host process stops, macOS removes the device.

The entitlement works only when an embedded Developer ID profile permits it.
On macOS 27.3, an ad-hoc test app with the entitlement and no profile stopped at launch with exit 137.
A device from this grant always reports `HIDVirtualDevice` and the transport `Virtual`, so an app can identify it.

## Function map

| Function | `CGEvent` today | Virtual HID | Verdict |
|---|---|---|---|
| Type at the Lock Screen | Works in signed `VetroHost.app` (PR `#202`) | Expected to work | No gain |
| Type in a Mac password prompt (`SecurityAgent`, `#200`) | Not measured, and reports conflict | The Host uses it (ADR 0023). No person saw it at a real prompt yet | Row R1 of the walk proves it |
| Type in a password field of a normal app | The Host gate of PR `#227` stops it | The same gate stops it | Policy, not technology |
| Globe key alone and Globe window shortcuts | Partial in third-party reports | Works in third-party reports | Candidate |
| Direct touch on the Mac picture from iPhone or iPad | Not possible | One third-party report on macOS 27, with a private property | Research only |
| Keyboard and relative mouse for games that read raw devices | Probably not seen | Expected to work | Candidate |
| Gamepad | Not possible | A raw HID reader saw Vetro's device. The Game Controller framework did not list it | Optional for games that read HID |
| Caps Lock state from the Mac | Not available | The Mac sends the LED state to the device | Small gain |
| Unicode text, emoji and dictation | Works | Not possible, because reports hold key positions | Keep `CGEvent` |
| Absolute pointer, scroll phases and momentum | Works | Worse, because pointer acceleration changes the position | Keep `CGEvent` |
| Mouse buttons 4 and 5 (`#164`) | `CGEvent` accepts them | No gain | Keep `CGEvent` |
| Apple Pencil pressure and tilt (`#165`) | The fields reach `NSEvent` | Not proven | Keep `CGEvent` |
| Media, volume and brightness keys | Works | Works | Keep `CGEvent` |
| Native trackpad gestures | Works for the current gestures | Not proven, and needs the Apple vendor ID | Out |
| iOS Simulator touch (`#163`) | Option and drag | Not suitable | Out |
| TCC consent dialogs, Touch ID, FileVault, logged-out Mac | Out of policy or reach | Out of policy or reach | Out |

## Rows to measure

The owner runs `scripts/probe-virtual-hid.sh` on macOS 27.3 with the signed probe app. The next section gives the steps.
Rows 1 to 10 each send one harmless key through `CGEventPost` and one through the virtual keyboard, with 0 passwords and 0 Return keys.
The run is valid only when row 1 types 1 character through each path. If it does not, record the entitlement and permission state and stop.
Each part also records the keyboard layout, the lock, the display, the front app and the app that holds the open password field (`IsSecureEventInputEnabled()`).

| Row | Target | `CGEventPost` | Virtual HID |
|---|---|---|---|
| 1 | Normal text field, as the positive control | not measured | not measured |
| 2 | Lock Screen | not measured | not measured |
| 3 | `SecurityAgent` prompt | not measured | not measured |
| 4 | Secure text field in the probe window | not measured | not measured |
| 5 | Password manager lock window | not measured | not measured |
| 6 | Normal text field with a second keyboard layout | not measured | not measured |
| 7 | Globe key alone | not measured | not measured |
| 8 | Probe window that logs `GCKeyboard` and `GCMouse` | not measured | not measured |
| 9 | Process stopped while a key is down | not measured | not measured |
| 10 | Dark display while the Mac is awake | not measured | not measured |
| 11 | Gamepad with our own device ID and the extended layout, read by `GCController` | not possible | not measured |
| 12 | Gamepad with a permitted device ID, as a local control of the connection only | not possible | not measured |

The report also records device creation, removal after close, Keyboard Setup Assistant, and each new permission prompt.

## How to run the probe

You need these things:

- the role Account Holder or Admin in the Apple account,
- a Mac with sound, Xcode for macOS 27 and an administrator account,
- Terminal in the folder of the repository.

Do steps 1 to 4 before the evening of the probe, because they use the Apple portal.

1. Run `scripts/probe-virtual-hid.sh`. It makes no device and prints the ID of this Mac. You need this ID in step 3.
2. In Xcode, open Settings, Accounts, and select your team. Click `Manage Certificates`. When the list has no `Apple Development` certificate of this Mac, click `+` and add one.
3. Open `https://developer.apple.com/account/resources`. The portal calls this page `Certificates, Identifiers & Profiles`.
   - In `Devices`, look for this Mac. When it is not there, click `+`, select macOS and give a name and the ID of step 1.
   - In `Identifiers`, click `+` and select `App IDs`. Give a description and the explicit bundle ID `uk.co.comonad.vetro.hid-probe`. Select HID Virtual Device (development) below `Capabilities` or in the tab `Capability Requests`. Click `Continue` and `Register`. When the portal does not show this row, stop and ask the person who maintains plan B18.
   - In `Profiles`, click `+` and select `Mac App Development`. Select this App ID, each certificate with your name and this Mac. Give a name, click `Generate` and then `Download`.
4. Type `scripts/probe-virtual-hid.sh --profile ` in Terminal, drag the file from Downloads into the window and press Return. The script only reads the profile. It names what is wrong, or it prints the full line for step 5. Keep the file in Downloads until the end of the probe.
5. Copy that line and run it. When you do not see the line any more, do step 4 again. The script builds, signs and starts the app. When macOS asks if `codesign` can use your key, type your login password and click `Always Allow`.
   The line has `--gamepad-id` with an ID for row 12, for example `0x1:0x3`. It comes from the system file in Sources, where the numbers are decimal. The repository holds no such ID, and the report shows the ID that you used.
6. In the probe window, click `Permit this app to control all applications`. System Settings opens at the page `System & App Protection Override`. The page `Accessibility` is another one, and the probe is never there. macOS shows no question. Click the add button of the list, choose `Virtual HID Probe` below `Recently Requested` and choose `Override System Protections`. The window then says that the permission is on. Click `Play the sound` and turn the volume up until you hear it.
7. Do row 1, then each other row. Each part has its own start button and its own text, and the large text says what to do now.
   - The app waits until the target is there, sends the key, counts for 2 seconds and then plays a sound. Touch nothing before the sound. After 60 seconds with no target it sends no key, and the reason is next to the start button. You can start the part again.
   - The app saves each part at once. In rows 2, 3, 5 and 7 it asks what you saw.
   - When Keyboard Setup Assistant opens, close it and click the probe window. The app waits for you.
   - When row 1 does not type 1 character in each part, also not in a second try, continue with step 8. The report then says what is wrong.
   - For row 10 you change the password delay of the Lock Screen. The script prints the old value at the start and puts it into the report.
8. Quit the app. The script prints the report and keeps it as `virtual-hid-report-<date>.md` in the current folder. Then it deletes the app and removes each of its permissions. Control-C in Terminal does the same.
   When you changed the password delay, the script and the report tell you to set it back. When `Virtual HID Probe` is still in the list of step 6, remove it there.

A second start of the app needs the permission and row 1 again. The report of the first start stays.
Give the report to the person who maintains plan B18. That person puts the two results of each row into the table above.

## What the probe never does

- With no profile it makes no device, and it exits with 3.
- It never sends a Return key, and it never reads or types a password. It has no Keychain call. The script reads only the list of the signing certificates, and `codesign` uses the key.
- It never locks the Mac. A person does that for row 2.
- It turns the display off for row 10 and opens a password prompt for row 3, each only after a person starts the part. The prompt runs `true`, so a password changes nothing.
- It uses vendor ID 1 for its own devices. No row starts before row 1 types 1 character through each path.
- It uses no fixed clock. It sends a key only after its target is there for 2 seconds, or for 3 seconds in rows 2, 3, 5 and 10.
- Before rows 2, 3, 5 and 10, the probe window must be free for 3 seconds. Only then the app opens the prompt, turns the display off or tells the person to act.
- The target is the probe window with its cursor, the Lock Screen, a dark display or an open password field. After 60 seconds with no target the report names the cause.
- Rows 3 and 5 do not start when another app already has a password field open. They also send no key while Keyboard Setup Assistant is in front.
- It sends an all-zero report before it closes a device. Row 9 is the exception, because it stops the process while the key is down.
- In row 9 a second process connects its keyboard first. It gets the permission for the key only after the last look of the app. When macOS refuses the key, the report says that no key was down.
- Row 12 sends no report. The driver of such a gamepad needs the report layout of its maker, so this row shows the connection only.
- It counts only from the last look to the sound. The sound of a part comes one time, after the count.
- Only row 6 uses the second keyboard layout. Each other row needs the layout of row 1.
- A part that does not start never deletes a result of another part or an earlier result.
- `formal/HidProbe.tla` holds these rules for one part at a time.

## Acceptance criteria

- Given no profile, a wrong profile or no `--run`, when the script runs, then it makes no device and names the reason [criterion:HID-PROBE-2].
- Given each row, then the app holds the rules of the last section [criterion:HID-PROBE-3].
- Given a finished or stopped run, then the script leaves no app, no process and no permission, and it keeps the report. The app has no Keychain call [criterion:HID-PROBE-4].
- Rows H2 and R1 of `first-day-device-walk.md` replace the criterion HID-PROBE-1 of plan B18.

| Criterion | Control | Test file |
|---|---|---|
| HID-PROBE-2 | `hid-probe-no-profile` | `scripts/verify-virtual-hid-probe.sh` |
| HID-PROBE-3 | `hid-probe-rules` | `scripts/verify-virtual-hid-probe.sh`, `scripts/virtual-hid-probe/check/ProbeCheck.swift` |
| HID-PROBE-4 | `hid-probe-leaves-nothing` | `scripts/verify-virtual-hid-probe.sh` |

## Sources

- Apple certificate rules. `https://developer.apple.com/help/account/certificates/replace-developer-id-certificates` and `https://developer.apple.com/support/developer-id/`.
- Apple capability steps. `https://developer.apple.com/help/account/capabilities/capability-requests` and `https://developer.apple.com/help/account/reference/provisioning-with-managed-capabilities`.
- Apple virtual device guide. `https://developer.apple.com/documentation/corehid/creatingvirtualdevices`.
- Accessibility grant for a virtual keyboard. `https://developer.apple.com/forums/thread/822647`.
- Kernel behaviour. `https://github.com/apple-oss-distributions/IOHIDFamily`, tag `IOHIDFamily-2238.120.5`. The macOS 27.3 code can differ.
- Gamepad IDs. `/System/Library/Extensions/AppleGameControllerPersonality.kext/Contents/Info.plist` on macOS 27.3, keys with `GCIOMatchVirtual`.
- Permission split in macOS 27.3. `https://developer.apple.com/news/?id=oqng0zjk`.
- Lock Screen baseline. `docs/reference/b18-s2-lock-screen-probe.md`.
