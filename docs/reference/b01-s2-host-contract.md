# B01/S2 Host Capture, Input Safety, and Menu Bar Contract

This document maps the criteria of B01/S2 to automated Swift Testing controls.

## Acceptance criteria

- Given an active macOS 27 display, when `CapturePipeline` starts, then `VTCompressionSession` emits low-latency HEVC or H.264 frames with `AllowFrameReordering == false` [criterion:HOST-CAP-1].
- Given `SessionStateMachine` with `inputEnabled == false`, when an `InputEvent` arrives, then `InputEngine` returns `.inputDisabledByHost` and injects zero `CGEvent` calls [criterion:HOST-INP-1].
- Given held keys or drag, when disconnect, revocation, TCC loss, or view-only fires, then `InputEngine` runs `releaseAllInputs()` leaving 0 stuck inputs [criterion:HOST-REL-1].
- Given `HostMac` sharing in the menu bar, then QR and manual Pairing details, revocation, a persistent badge, and a view-only switch work [criterion:HOST-SEC-1].
- Given missing Accessibility consent, `HostMac` enters forced view-only mode with a banner, clears its badge on stop, and runs 0 polls [criterion:HOST-TCC-1].
- Given a locked macOS screen or active Secure Event Input, `HostMac` and `InputEngine` release held inputs and inject 0 regular events [criterion:HOST-LOCK-INP-1].
