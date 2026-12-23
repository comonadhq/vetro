# The picture of a still Mac screen

This contract gives the facts of issue #272: the phone shows the current Mac screen at once, also when nothing on the Mac moves.

## Newest picture

- `CaptureSessionCoordinator` keeps the newest captured picture of the active capture, and notes if it went out (`Sources/CapturePipeline/CaptureSessionCoordinator+LatestFrame.swift`).
- A request from the phone sends that picture again as a full picture. Its time stamp is 1 microsecond later, because the encoder needs a time that rises.
- A change that arrives while the Host sends waits for the end of that send. Only the newest waiting change goes out.
- When a slow connection recovers, the newest picture goes out with no new change.
- During a size change of a shared window, the Host holds the newest frame and handles it after the change.

## Privacy

- The picture stays in memory only, and only for one capture.
- A stop, a new capture, a lost stream and a new surface number remove it. So no later phone gets a picture from before.

## Capture queue

- `ScreenCaptureKitSource` asks for 3 pictures in the capture queue. The Host keeps one of them, and the capture still has the 2 that it had before.

## Formal model

- `formal/VideoSinkRecovery.tla` has the stored picture of the Host. In the model, a request with a stored picture always gets an answer, and a new capture starts with no picture.

## Acceptance criteria

- Given a still Mac screen, then a request, the end of a send and a recovered connection send the newest picture. A new capture or a new surface sends none from before [criterion:HOST-STILL-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| HOST-STILL-1 | `host-still-screen-request`, `host-last-change-arrives`, `host-still-screen-recovery`, `host-no-old-picture`, `host-last-window-size` | `Tests/CapturePipelineTests/CaptureStillScreenTests.swift` |
