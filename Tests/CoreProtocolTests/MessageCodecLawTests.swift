import Foundation
import Testing
@testable import CoreProtocol

@Suite("Control, Input, and Media Codec Round-Trip Laws")
struct MessageCodecLawTests {
    @Test("ControlMessage round-trip law", arguments: Self.sampleControlMessages)
    func controlMessageRoundTrips(message: ControlMessage) throws {
        let encoded = try message.encode()
        let decoded = try ControlMessage.decode(encoded)
        #expect(decoded == message)
    }

    @Test("InputEvent round-trip law", arguments: [
        InputEvent.pointerMove(normalizedX: 0.0, normalizedY: 1.0),
        InputEvent.pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.25),
        InputEvent.scroll(deltaX: -12.5, deltaY: 34.25, isPrecise: true),
        InputEvent.key(scancode: 0x06, isDown: true, modifiers: [.command, .shift]),
        InputEvent.dictatedText("ship vetro m0"),
        InputEvent.systemAction(.missionControl)
    ])
    func inputEventRoundTrips(event: InputEvent) throws {
        let encoded = try event.encode()
        let decoded = try InputEvent.decode(encoded)
        #expect(decoded == event)
    }

    @Test("Baseline and swipe SystemAction values 1 to 8 round-trip [control:wire-system-actions]")
    func systemActionWireBoundsAndRoundTrip() throws {
        #expect(SystemAction.appExpose.rawValue == 6)
        #expect(SystemAction.showDesktop.rawValue == 7)
        #expect(SystemAction.showApps.rawValue == 8)
        for rawValue in UInt8(1) ... UInt8(8) {
            let decoded = try InputEvent.decode(Data([6, rawValue]))
            let reencoded = try decoded.encode()
            #expect(reencoded == Data([6, rawValue]))
            #expect(try InputEvent.decode(reencoded) == decoded)
        }
    }

    @Test(
        "All 16 SystemAction values round-trip at v6 and 0 or 17 fail [control:wire-media-system-actions-v6]"
    )
    func mediaSystemActionsWireBoundsAndRoundTrip() throws {
        #expect(ControlMessage.currentProtocolVersion >= 6)
        #expect(SystemAction.allCases.count == 16)
        #expect(SystemAction.brightnessDown.rawValue == 9)
        #expect(SystemAction.brightnessUp.rawValue == 10)
        #expect(SystemAction.mediaPrevious.rawValue == 11)
        #expect(SystemAction.mediaPlayPause.rawValue == 12)
        #expect(SystemAction.mediaNext.rawValue == 13)
        #expect(SystemAction.volumeMute.rawValue == 14)
        #expect(SystemAction.volumeDown.rawValue == 15)
        #expect(SystemAction.volumeUp.rawValue == 16)
        for rawValue in UInt8(1) ... UInt8(16) {
            let decoded = try InputEvent.decode(Data([6, rawValue]))
            let reencoded = try decoded.encode()
            #expect(reencoded == Data([6, rawValue]))
            #expect(try InputEvent.decode(reencoded) == decoded)
        }
        for action in SystemAction.allCases {
            let event = InputEvent.systemAction(action)
            #expect(try InputEvent.decode(event.encode()) == event)
        }
        for invalidRaw in [UInt8(0), UInt8(17)] {
            #expect(throws: ProtocolError.valueOutOfRange("unknown system action \(invalidRaw)")) {
                _ = try InputEvent.decode(Data([6, invalidRaw]))
            }
        }
    }

    @Test(
        "Scroll phases and contentZoom tag 7 round-trip and reject bad bytes [control:wire-scroll-and-zoom-v5]"
    )
    func scrollPhasesAndContentZoomWireBounds() throws {
        let plain = InputEvent.scroll(deltaX: 1.5, deltaY: -12.5, isPrecise: true, phase: .none)
        #expect(try InputEvent.decode(plain.encode()) == plain)
        for phase in ScrollPhase.allCases {
            let event = InputEvent.scroll(deltaX: 1.5, deltaY: -12.5, isPrecise: true, phase: .active(phase))
            #expect(try InputEvent.decode(event.encode()) == event)
        }
        for momentum in ScrollMomentumPhase.allCases {
            let event = InputEvent.scroll(deltaX: 0, deltaY: -6.25, isPrecise: true, phase: .momentum(momentum))
            #expect(try InputEvent.decode(event.encode()) == event)
        }

        let bothError = ProtocolError.valueOutOfRange("scroll cannot carry active and momentum phase together")
        #expect(throws: ProtocolError.valueOutOfRange("unknown scroll phase 6")) {
            _ = try InputEvent.decode(Self.rawScrollWire(dx: 0, dy: 0, phase: 6, momentum: 0))
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown scroll momentum phase 4")) {
            _ = try InputEvent.decode(Self.rawScrollWire(dx: 0, dy: 0, phase: 0, momentum: 4))
        }
        #expect(throws: bothError) {
            _ = try InputEvent.decode(Self.rawScrollWire(dx: 0, dy: -1, phase: 1, momentum: 1))
        }
        #expect(throws: ProtocolError.valueOutOfRange("non-finite float")) {
            _ = try InputEvent.decode(Self.rawScrollWire(dx: .nan, dy: 0, phase: 0, momentum: 0))
        }

        for phase in ContentZoomPhase.allCases {
            let event = InputEvent.contentZoom(phase: phase, magnificationDelta: 0.25)
            let encoded = try event.encode()
            #expect(encoded.first == 7)
            #expect(try InputEvent.decode(encoded) == event)
        }
        for invalidRaw in [UInt8(0), UInt8(5)] {
            #expect(throws: ProtocolError.valueOutOfRange("unknown content zoom phase \(invalidRaw)")) {
                _ = try InputEvent.decode(Self.rawContentZoomWire(phase: invalidRaw, delta: 0.1))
            }
        }
        #expect(throws: ProtocolError.valueOutOfRange("magnification delta must be finite")) {
            _ = try InputEvent.contentZoom(phase: .changed, magnificationDelta: .infinity).encode()
        }
        #expect(throws: ProtocolError.valueOutOfRange("non-finite float")) {
            _ = try InputEvent.decode(Self.rawContentZoomWire(phase: 2, delta: .nan))
        }
    }

    private static func rawScrollWire(dx: Float, dy: Float, phase: UInt8, momentum: UInt8) -> Data {
        var writer = BinaryWriter()
        writer.writeUInt8(3)
        writer.writeFloat(dx)
        writer.writeFloat(dy)
        writer.writeBool(true)
        writer.writeUInt8(phase)
        writer.writeUInt8(momentum)
        return writer.data
    }

    private static func rawContentZoomWire(phase: UInt8, delta: Float) -> Data {
        var writer = BinaryWriter()
        writer.writeUInt8(7)
        writer.writeUInt8(phase)
        writer.writeFloat(delta)
        return writer.data
    }

    @Test("SurfaceInput round-trip law and zero revision rejection")
    func surfaceInputRoundTrips() throws {
        let input = try SurfaceInput(
            surfaceRevision: 7,
            event: .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.75)
        )
        let encoded = try input.encode()
        #expect(try SurfaceInput.decode(encoded) == input)

        #expect(throws: ProtocolError.valueOutOfRange("surface revision must be positive")) {
            _ = try SurfaceInput(surfaceRevision: 0, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
        }
        var zeroRevisionBytes = Data(repeating: 0, count: 8)
        try zeroRevisionBytes.append(InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5).encode())
        #expect(throws: ProtocolError.valueOutOfRange("surface revision must be positive")) {
            _ = try SurfaceInput.decode(zeroRevisionBytes)
        }
    }

    @Test("Out-of-bounds or NaN pointer coordinates fail validation", arguments: [
        Float(-0.01),
        Float(1.01),
        Float.nan,
        Float.infinity
    ])
    func invalidPointerCoordinateRejected(badX: Float) {
        #expect(throws: ProtocolError.self) {
            _ = try InputEvent.pointerMove(normalizedX: badX, normalizedY: 0.5).encode()
        }
    }

    @Test("VideoFramePacket and AudioFramePacket round-trip cleanly")
    func mediaPacketsRoundTrip() throws {
        let video = try VideoFramePacket(
            surfaceRevision: 3,
            sequence: 7,
            timestampUs: 16666,
            codec: .hevc,
            isKeyframe: true,
            width: 1920,
            height: 1080,
            payload: Data([0x00, 0x00, 0x00, 0x01, 0x40])
        )
        #expect(try VideoFramePacket.decode(video.encode()) == video)
        #expect(throws: ProtocolError.valueOutOfRange("surface revision must be positive")) {
            _ = try VideoFramePacket(
                surfaceRevision: 0,
                sequence: 1,
                timestampUs: 1,
                codec: .hevc,
                isKeyframe: true,
                width: 1920,
                height: 1080,
                payload: Data([0x01])
            )
        }

        let audio = try AudioFramePacket(
            sequence: 19,
            timestampUs: 20000,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: Data([0xAA, 0xBB, 0xCC])
        )
        #expect(try AudioFramePacket.decode(audio.encode()) == audio)
    }
}

private extension MessageCodecLawTests {
    static var sampleControlMessages: [ControlMessage] {
        let requestID = UUID(uuidString: "00000000-0000-4000-8000-000000000042") ?? UUID()
        guard let identity = try? WindowIdentity(windowID: 99, ownerPID: 512, catalogRevision: 4),
              let viewport = try? ViewportPixels(width: 2360, height: 1640),
              let window = try? WindowDescriptor(
                  identity: identity,
                  title: "Terminal",
                  applicationName: "Terminal",
                  bundleID: "com.apple.Terminal",
                  availability: .visible
              ),
              let displayOutcome = try? SurfaceOutcome(
                  requestID: requestID,
                  surfaceRevision: 5,
                  surface: .display(DisplaySurfaceInfo(
                      displayID: 42,
                      isVirtual: true,
                      aspect: .viewport,
                      width: 1180,
                      height: 820,
                      scaleFactor: 2
                  )),
                  rejection: nil
              ),
              let windowOutcome = try? SurfaceOutcome(
                  requestID: nil,
                  surfaceRevision: 6,
                  surface: .window(WindowSurfaceInfo(
                      identity: identity,
                      title: "Terminal",
                      applicationName: "Terminal",
                      width: 900,
                      height: 600,
                      scaleFactor: 2
                  )),
                  rejection: nil
              ),
              let unavailableOutcome = try? SurfaceOutcome(
                  requestID: requestID,
                  surfaceRevision: 0,
                  surface: .unavailable(.noDisplays),
                  rejection: .virtualDisplayUnavailable
              ),
              let resourceSnapshot = try? HostResourceSnapshot(
                  cpuUsagePermille: 350,
                  memoryUsedBytes: 8_000_000_000,
                  memoryAvailableBytes: 8_000_000_000,
                  memoryTotalBytes: 16_000_000_000,
                  diskAvailableBytes: 120_000_000_000,
                  diskTotalBytes: 512_000_000_000,
                  uptimeSeconds: 12345,
                  battery: HostBatteryState(percent: 78, isCharging: false)
              ),
              let careAppList = try? CareAppList(
                  requestID: requestID,
                  apps: [InstalledAppDescriptor(
                      name: "Sketch",
                      bundleID: "com.bohemiancoding.sketch3",
                      bundlePath: "/Applications/Sketch.app",
                      sizeBytes: 120_000_000,
                      denialReason: nil
                  )],
                  omittedAppCount: 0,
                  didHitTimeLimit: false
              ),
              let cleanupPreview = try? CleanupPreviewPayload(
                  requestID: requestID,
                  previewID: requestID,
                  entries: [CleanupPreviewEntry(
                      path: "~/Library/Caches/com.example/a.bin",
                      sizeBytes: 4096,
                      category: .userCaches
                  )],
                  skippedEntries: [],
                  totalBytes: 4096,
                  omittedEntryCount: 0,
                  omittedSkippedCount: 0,
                  didHitTimeLimit: false
              ),
              let careResult = try? CareActionResult(
                  requestID: requestID,
                  previewID: requestID,
                  action: .cleanupConfirm,
                  status: .done,
                  removedCount: 1,
                  freedBytes: 4096
              )
        else {
            return []
        }
        return [
            .hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "Alex iPhone",
                    supportsHEVC: true,
                    features: .v1Baseline
                )
            ),
            .welcome(
                WelcomePayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    hostName: "Studio Mac",
                    displays: [DisplayDescriptor(id: 1, name: "Main", width: 2560, height: 1440, scaleFactor: 2)],
                    inputEnabled: true,
                    features: .v1Baseline
                )
            ),
            .selectDisplay(requestID: requestID, displayID: 42),
            .focusWindow(requestID: requestID, identity: nil),
            .focusWindow(requestID: requestID, identity: identity),
            .setInputEnabled(false),
            .requestKeyframe,
            .ping(timestampMs: 1_700_000_000_000),
            .pong(timestampMs: 1_700_000_000_012),
            .clipboardFromHost(generation: 1, revision: 1, text: "copied text"),
            .setClipboardSync(enabled: true, generation: 1),
            .clipboardPush(requestID: requestID, text: "pushed text"),
            .clipboardPushResult(requestID: requestID, .applied),
            .frontmostApp(try? FrontmostAppBundleID("com.apple.Terminal")),
            .frontmostApp(nil),
            .revokeSession(reason: .peerRevoked),
            .revokeSession(reason: .hostSleeping),
            .lockMac(requestID: requestID),
            .sleepMac(requestID: requestID),
            .powerActionResult(PowerActionResult(requestID: requestID, action: .lock, status: .done)),
            .setResourceWatch(enabled: true),
            .resourceSnapshot(resourceSnapshot),
            .listCareApps(requestID: requestID),
            .careAppList(careAppList),
            .requestCarePreview(requestID: requestID, target: .cleanup),
            .carePreview(.cleanup(cleanupPreview)),
            .confirmCarePreview(requestID: requestID, previewID: requestID, kind: .cleanup),
            .cancelCarePreview(requestID: requestID, previewID: requestID, kind: .uninstall),
            .careActionResult(careResult),
            .configureVirtualDisplay(
                requestID: requestID,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .retina16by10)
            ),
            .configureVirtualDisplay(requestID: requestID, request: nil),
            .displaysUpdated([DisplayDescriptor(
                id: 2,
                name: "Vetro Display",
                width: 1920,
                height: 1200,
                scaleFactor: 2
            )]),
            .listWindows(requestID: requestID),
            .windowList(requestID: requestID, catalogRevision: 4, windows: [window]),
            .surfaceChanged(displayOutcome),
            .surfaceChanged(windowOutcome),
            .surfaceChanged(unavailableOutcome),
            .requestSurfaceSync(requestID: requestID),
            .clientSignInRequest(url: "https://login.tailscale.com/a/1a2b3c4d5e6f"),
            .clientSignInRequest(url: Self.signInURL(byteCount: ControlMessage.maxSignInURLBytes))
        ]
    }

    @Test("Client sign-in request fails to encode and decode a URL over the byte limit")
    func clientSignInRequestRejectsLongURL() throws {
        let longURL = Self.signInURL(byteCount: ControlMessage.maxSignInURLBytes + 1)
        let limitError = ProtocolError.valueOutOfRange(
            "string exceeds \(ControlMessage.maxSignInURLBytes) UTF-8 bytes"
        )
        #expect(throws: limitError) {
            _ = try ControlMessage.clientSignInRequest(url: longURL).encode()
        }

        var wire = BinaryWriter()
        wire.writeUInt8(17)
        try wire.writeString(longURL, maxBytes: longURL.utf8.count)
        #expect(throws: limitError) {
            _ = try ControlMessage.decode(wire.data)
        }
    }

    private static func signInURL(byteCount: Int) -> String {
        let prefix = "https://login.tailscale.com/a/"
        return prefix + String(repeating: "c", count: byteCount - prefix.utf8.count)
    }
}
