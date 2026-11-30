# B02/S1 Client Workspace Video, Input, and Pairing Contract

This document maps the criteria of B02/S1 to automated Swift Testing controls.

## Acceptance criteria

- Given encoded HEVC or H.264 frames from `HostMac`, when `HardwareVideoRenderer` decodes them, then frames render at 60 fps with a `Predicted Cursor` [criterion:CLI-VID-1].
- Given a `.failed` `AVSampleBufferDisplayLayer` after backgrounding or frame drops, then `ClientApple` rebuilds the decoder and sends `requestKeyframe` [criterion:CLI-REC-1].
- Given trackpad touches, then tap, right-click, scroll, hold-then-drag with haptic cue, and 3-finger swipes emit exact `InputEvent` values [criterion:CLI-GEST-1].
- Given a physical keyboard, when focus leaves workspace or disconnects, then `ClientApple` emits synthetic key-up, pauses forwarding, and updates Input Check counters [criterion:CLI-KBD-1].
- Given a valid QR URI or manual Pairing fields, then `ClientApple` saves device-only Keychain keys or rolls back on write error [criterion:CLI-PAIR-1].
