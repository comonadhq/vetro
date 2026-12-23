# B18/S3 Apple Virtual HID Grant, Function Map and Probe

This document tells how the Host uses `com.apple.developer.hid.virtual.device`, which functions it can add, and which rows the probe must measure.
The plan in `docs/plans/vetro-v1/B18.md` holds the decisions and open questions.
The project did not create a virtual device with this grant yet. Each virtual HID verdict below comes from Apple sources, macOS files or third-party reports.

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
| Type in a Mac password prompt (`SecurityAgent`, `#200`) | Not measured, and reports conflict | One third-party report with a different device type | Probe decides |
| Type in a password field of a normal app | The Host gate of PR `#227` stops it | The same gate stops it | Policy, not technology |
| Globe key alone and Globe window shortcuts | Partial in third-party reports | Works in third-party reports | Candidate |
| Direct touch on the Mac picture from iPhone or iPad | Not possible | One third-party report on macOS 27, with a private property | Research only |
| Keyboard and relative mouse for games that read raw devices | Probably not seen | Expected to work | Candidate |
| Gamepad | Not possible | Third-party reports show it with a permitted device ID. Our own ID with the extended gamepad layout can also work | Probe decides |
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

The owner runs `scripts/probe-virtual-hid.sh` on macOS 27.3 with the signed probe app.
Rows 1 to 10 each send one harmless key through `CGEventPost` and one through the virtual keyboard, with 0 passwords and 0 Return keys.
The run is valid only when row 1 types 1 character through each path. If it does not, record the entitlement and permission state and stop.
Rows 2, 3 and 5 also record the active keyboard layout, `CGSSessionScreenIsLocked` and `IsSecureEventInputEnabled()`.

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
| 12 | Gamepad with a permitted device ID, as a local control only | not possible | not measured |

The report also records device creation, removal after close, Keyboard Setup Assistant, and each new permission prompt.

## Sources

- Apple certificate rules. `https://developer.apple.com/help/account/certificates/replace-developer-id-certificates` and `https://developer.apple.com/support/developer-id/`.
- Apple capability steps. `https://developer.apple.com/help/account/capabilities/capability-requests` and `https://developer.apple.com/help/account/reference/provisioning-with-managed-capabilities`.
- Apple virtual device guide. `https://developer.apple.com/documentation/corehid/creatingvirtualdevices`.
- Accessibility grant for a virtual keyboard. `https://developer.apple.com/forums/thread/822647`.
- Kernel behaviour. `https://github.com/apple-oss-distributions/IOHIDFamily`, tag `IOHIDFamily-2238.120.5`. The macOS 27.3 code can differ.
- Gamepad IDs. `/System/Library/Extensions/AppleGameControllerPersonality.kext/Contents/Info.plist` on macOS 27.3, keys with `GCIOMatchVirtual`.
- Permission split in macOS 27.3. `https://developer.apple.com/news/?id=oqng0zjk`.
- Lock Screen baseline. `docs/reference/b18-s2-lock-screen-probe.md`.
