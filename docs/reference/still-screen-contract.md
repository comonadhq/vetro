# The picture of a still Mac screen

This contract gives the facts of issue #272: the phone shows the current Mac screen at once, also when nothing on the Mac moves.

## Newest picture

- `CaptureSessionCoordinator` keeps the newest captured picture of the active capture, and notes if it went out (`Sources/CapturePipeline/CaptureSessionCoordinator+LatestFrame.swift`).
- A request from the phone sends that picture again as a full picture. Its time stamp is 1 microsecond later, because the encoder needs a time that rises.
- A change that arrives while the Host sends waits for the end of that send. Only the newest waiting change goes out.
- When a slow connection recovers, the Host sends the newest picture only if the connection lost it. Without this rule, the picture itself can fill the slow connection and start the next recovery, with no end.
- When the encoder drops a picture, the Host tries it 3 times in total.
- During a size change of a shared window, the Host holds the newest frame and handles it after the change.
- Frames can arrive in the wrong order. The Host drops a frame that is older than the newest one of the same capture.

## Send queue

- On a local or Tailscale connection, the queue has space for 2 pictures (`Sources/NetworkAdapters/HostSessionArbiter+MediaLanes.swift`).
- With a full queue, the next picture waits for space. Changes that come in this time become one newest picture. A full picture does not wait, because it replaces the older ones.
- The end of the Session ends the wait.
- The capture tells the queue the number of each surface that ends (`CaptureSessionCoordinator.setSurfaceEndHandler`). A surface ends at a stop, a new capture, a new window size and a lost display. The queue then removes each picture of that surface, refuses each later one, and ends the wait of a picture (`MediaLaneQueues.endSurface`).
- At most the one picture that is already in the write can finish. The Host encrypted it, so a drop breaks the order of the encryption and ends the Session.
- A removed picture does not count as a loss, so the bitrate stays.
- On a Cloudflare tunnel, the queue drops a change and reports the gap. The Host then sends the newest picture as a full picture.

## Display layer of the phone

- After a short network stop, the phone can receive many pictures at once. It sends them to the display layer without a delay.
- The layer can skip pictures in the middle. It must keep the last picture until a new one arrives.
- In the simulator, `LastFrameBurstTests` sends 20 groups of 12 pictures with each codec, HEVC and H.264. The last picture changes between light and dark. The test reads the picture from the display layer while the processor is busy. It checks the same picture again after 100 ms.

## Privacy

- The picture stays in memory only, and only for one capture.
- A stop, a new capture, a lost stream or window and a new surface number remove it. A closed window ends its capture at once, as a closed display does. So no later phone gets a picture from before.

## Capture queue

- `ScreenCaptureKitSource` asks for 6 pictures in the capture queue. The Host can keep 4 of them: the stored one, the one in the encoder, the one in a size change and the held one. One more can be on its way to the Host, so the capture always has a free one.

## Formal model

- `formal/VideoSinkRecovery.tla` has the stored picture of the Host. In the model, a request with a stored picture always gets an answer, and a new capture starts with no picture.
- `formal/EndedSurface.tla` has the queue, the write and the end of a surface. No picture of an ended surface waits, and no old picture leaves after a new one.

## Acceptance criteria

- Given a busy phone and a burst of pictures, then the last picture shows. It stays while the Mac screen is still [criterion:CLI-LAST-1].
- Given pictures in the send queue, when the capture stops or changes, then only the picture in the write can still leave. The first picture of the next capture arrives [criterion:HOST-STILL-3].
- Given a full send queue, then the last picture waits and arrives, and the end of the Session ends the wait [criterion:HOST-STILL-2].
- Given a still Mac screen, then a request, the end of a send and a recovered connection send the newest picture. A new capture or a new surface sends none from before [criterion:HOST-STILL-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| HOST-STILL-1 | `host-still-screen-request`, `host-last-change-arrives`, `host-still-screen-recovery`, `host-still-screen-no-repeat`, `host-encoder-drop`, `host-no-old-picture`, `host-last-window-size` | `Tests/CapturePipelineTests/CaptureStillScreenTests.swift` |
| HOST-STILL-2 | `quic-last-picture-waits`, `quic-wait-ends-with-session` | `Tests/NetworkAdaptersTests/QuicLastPictureTests.swift` |
| HOST-STILL-3 | `lane-ended-surface`, `lane-ended-surface-order` | `Tests/TransportCoreTests/MediaLaneQueuesTests.swift` |
| HOST-STILL-3 | `quic-ended-surface` | `Tests/NetworkAdaptersTests/QuicLastPictureTests.swift` |
| HOST-STILL-3 | `wss-ended-surface`, `wss-ended-surface-session` | `Tests/NetworkAdaptersTests/EndedSurfaceWebSocketTests.swift` |
| HOST-STILL-3 | `host-surface-end` | `Tests/CapturePipelineTests/CaptureSurfaceEndTests.swift` |
| HOST-STILL-3 | `host-ended-surface` | `apps/HostMacTests/HostDisplayAndFocusTests.swift` |
| CLI-LAST-1 | `client-video-burst-last-frame` | `apps/ClientAppleTests/LastFrameBurstTests.swift` |
