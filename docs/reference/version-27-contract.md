# Version 27 of the apps

This contract gives the facts of ADR 0015: which systems the apps support, and how the Client uses the interfaces of version 27.

## Supported systems

- `project.yml`, `Package.swift` and `Packages/VetroTailnet/Package.swift` name version 27.0 for iOS and macOS.
- The Mac targets build for `arm64` only. The Sparkle framework comes ready built and keeps its Intel part.
- The Go library for Tailscale has no Intel part (`docs/reference/ci-checks-contract.md`). So the Client also builds for `arm64` only in the simulator.
- `scripts/generate-host-appcast.sh` gives `minimumSystemVersion` 27.0 to each new release. Sparkle offers no such release to a Mac on macOS 26.
- When a phone checks such a Mac for updates, it says that the Mac cannot run the newest version. It does not ask for another try.
- `scripts/generate-homebrew-cask.sh` names `golden_gate` as the minimum system.
- `scripts/package-host-dmg.sh` makes the disk image with `diskutil image create`. The older command is deprecated. It also mounts the image, and it stops when another program uses the image at that time.

## Picture

- `AVSampleBufferDisplaySink` sends each sample to an `AVSampleBufferVideoRenderer.Receiver`. The answer says if the renderer took the sample.
- When the renderer refuses a full picture, the Client flushes the renderer and sends the same picture one more time. It asks for a new picture only when a changed part fails.
- A decode error that comes later arrives as a rendering event. The Client then flushes the renderer and asks for one new picture, also when the Mac screen is still and no next frame comes.
- The Host answers at once with its newest picture (`docs/reference/still-screen-contract.md`).
- In the background, iOS can stop the decoder. The Client drops each frame there, so an answer in the background is lost. The Client asks again each time it becomes active.
- The privacy cover replaces the layer, its synchronizer and its receiver. The Client ignores the events of the removed layer.

## Dictation and sound

- `OnDeviceDictationEngine` uses the audio tap of version 27, and copies each buffer before it leaves the audio thread.
- Dictation stops when the system ends the audio session, for example for a call.
- `ClientAudioPlaybackEngine` handles an error when it connects the player to the mixer.

## Formal model

- `formal/VideoSinkRecovery.tla` and `formal/VideoSinkRecovery.cfg` model a good picture, a broken picture, a lost frame and a lost answer in the background.
- The model also has the privacy cover and the stored picture of the Host.
- In the model, a visible screen always streams or gets an answer, and a covered screen shows no picture.

## Acceptance criteria

- Given a new Mac release, then the build settings, the update feed and the cask name version 27. The main program has only the Apple silicon part [criterion:VERSION-27-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| VERSION-27-1 | `host-release-version-27` | `scripts/verify-host-dmg-packaging.sh` |
| CLI-REC-1 | `client-video-broken-still-frame`, `client-video-refused-keyframe`, `client-video-return-request` | `apps/ClientAppleTests/HardwareVideoRendererKeyframeTests.swift` |
