#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import CoreVideo
    import CryptoNoise
    import Foundation
    import InputEngine
    import Synchronization
    import Testing
    import TransportCore
    @testable import NetworkAdapters

    private final class IntegrationDisplayInjector: HIDEventInjector, @unchecked Sendable {
        private let actions = Mutex<[InjectedHIDAction]>([])

        func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            actions.withLock { $0.append(action) }
        }

        func recorded() -> [InjectedHIDAction] {
            actions.withLock { $0 }
        }
    }

    private struct IntegrationAlwaysTrustedChecker: AccessibilityPermissionChecking {
        func isAccessibilityTrusted() -> Bool {
            true
        }
    }

    private struct IntegrationUnlockedSecurityChecker: InputSessionSecurityChecking {
        func isScreenLocked() -> Bool {
            false
        }

        func isSecureEventInputEnabled() -> Bool {
            false
        }
    }

    private actor IntegrationCaptureSource: DisplayCaptureSource, WindowCaptureSource {
        private let displays: [DisplayDescriptor]
        private let windowEntry: AdvertisedWindowEntry
        private var windowHandler: (@Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void)?

        init(displays: [DisplayDescriptor], windowEntry: AdvertisedWindowEntry) {
            self.displays = displays
            self.windowEntry = windowEntry
        }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            displays
        }

        func startCapture(
            streamID _: UUID,
            displayID: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            guard displays.contains(where: { $0.id == displayID }) else {
                throw .displayNotFound(displayID)
            }
        }

        func stopCapture(streamID _: UUID?) async {
            windowHandler = nil
        }

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            [windowEntry]
        }

        func startWindowCapture(
            streamID _: UUID,
            identity: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive _: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            guard identity == windowEntry.descriptor.identity else {
                throw .windowNotFound(identity.windowID)
            }
            windowHandler = onFrame
        }

        func emitInitialWindowFrame() throws {
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                800,
                400,
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                nil,
                &pixelBuffer
            )
            guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                throw CaptureError.streamFailed("integration buffer creation failed")
            }
            let frame = windowEntry.windowFrameGlobalPoints
            let geometry = try CapturedWindowFrameGeometry(
                windowFrameGlobalPoints: frame,
                contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: frame.width, height: frame.height),
                contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 800, height: 400),
                videoSize: ViewportPixels(width: 800, height: 400)
            )
            windowHandler?(CapturedPixelBuffer(buffer), 1000, geometry)
        }
    }

    private actor IntegrationVideoEncoder: VideoFrameEncoder {
        func encodeFrame(
            pixelBuffer _: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe _: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            do {
                return try VideoFramePacket(
                    sequence: 0,
                    timestampUs: presentationTimestampUs,
                    codec: .h264,
                    isKeyframe: true,
                    width: 640,
                    height: 360,
                    payload: Data([0x00, 0x00, 0x00, 0x01, 0x65])
                )
            } catch {
                throw .protocolViolation(error)
            }
        }

        func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
        func requestNextKeyframe() async {}
        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
            false
        }

        func invalidate() async {}
    }

    private struct IntegrationDisplayFocusRig {
        let hostKey: NoisePrivateKey
        let clientKey: NoisePrivateKey
        let arbiter: HostSessionArbiter
        let server: HostDualWebSocketServer
        let port: UInt16
        let source: IntegrationCaptureSource
        let coordinator: CaptureSessionCoordinator
        let injector: IntegrationDisplayInjector
        let windowIdentity: WindowIdentity
    }

    private struct IntegrationDispatchContext: Sendable {
        let coordinator: CaptureSessionCoordinator
        let inputEngine: InputEngine
        let displays: [DisplayDescriptor]
        let windowEntry: AdvertisedWindowEntry
    }

    @Suite("TransportIntegration Protocol v3 Display Switch, Focus Window, and Version Rejection", .loopbackNetwork)
    struct TransportIntegrationDisplayFocusTests {
        @Test(
            "Noise v2 Dual-WSS switches to Focus Window and enforces token safety [control:vd-integration-quic-dualwss]"
        )
        func noiseV2DualWSSDisplaySwitchFocusWindowMappingAndTeardown() async throws {
            let rig = try await makeDisplayFocusIntegrationRig()
            defer {
                Task {
                    await rig.server.stop()
                    await rig.coordinator.stop()
                }
            }

            let client = ClientDualWebSocketTransport(clientStaticKey: rig.clientKey, heartbeatPolicy: .disabled)
            let endpoint = try DualWebSocketEndpoint(loopbackPort: rig.port)
            _ = try await client.connect(endpoint: endpoint, hostPublicKey: rig.hostKey.publicKey)
            defer { Task { await client.close() } }

            let hello = try ControlMessage.hello(HelloPayload(deviceName: "iPad", supportsHEVC: true)).encode()
            try await client.sendFrame(WireFrame(channel: .control, payload: hello))
            let welcomeFrame = try await client.receiveFrame()
            guard case let .welcome(welcome) = try ControlMessage.decode(welcomeFrame.payload),
                  welcome.protocolVersion == ControlMessage.currentProtocolVersion,
                  welcome.inputEnabled else {
                Issue.record("Expected a current-version welcome")
                return
            }
            let initSurface = try await client.receiveFrame()
            guard case let .surfaceChanged(initialOutcome) = try ControlMessage.decode(initSurface.payload) else {
                Issue.record("Expected initial surfaceChanged")
                return
            }
            #expect(initialOutcome.surfaceRevision == 1)

            let keyDown = try SurfaceInput(
                surfaceRevision: 1,
                event: .key(scancode: 0, isDown: true, modifiers: [])
            ).encode()
            try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
            try await waitUntilIntegrationCondition {
                rig.injector.recorded().contains(.key(scancode: 0, isDown: true, modifiers: []))
            }

            let focusRequestID = UUID()
            let focusPayload = try ControlMessage.focusWindow(
                requestID: focusRequestID,
                identity: rig.windowIdentity
            ).encode()
            try await client.sendFrame(WireFrame(channel: .control, payload: focusPayload))
            let focusFrame = try await client.receiveFrame()
            guard case let .surfaceChanged(focusOutcome) = try ControlMessage.decode(focusFrame.payload) else {
                Issue.record("Expected Focus Window surfaceChanged")
                return
            }
            #expect(focusOutcome.requestID == focusRequestID)
            #expect(focusOutcome.surfaceRevision == 2)
            #expect(rig.injector.recorded().contains(.key(scancode: 0, isDown: false, modifiers: [])))

            try await rig.source.emitInitialWindowFrame()
            try await waitUntilIntegrationCondition { await rig.coordinator.encodedFrameCount >= 1 }
            try await sendStaleAndValidWindowPointerInputs(on: client, injector: rig.injector)
            await client.close()
            try await waitUntilIntegrationCondition { await rig.arbiter.activeSessionID == nil }
        }

        @Test(
            "Loopback QUIC and Dual-WSS reject v1 and v2 hello cleanly [control:vd-integration-proto-v1-reject]"
        )
        func quicAndDualWSSRejectProtocolV1AndV2HelloCleanly() async throws {
            let hostKey = NoisePrivateKey()
            let clientKey = NoisePrivateKey()
            let peerStore = InMemoryPeerStore()
            try await peerStore.savePeer(
                PairedPeer(id: "c1", name: "Legacy", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            )
            let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, defaultInputEnabled: true)
            let quicServer = HostQuicServer(arbiter: arbiter, configuration: HostQuicConfiguration(hostName: "Mac"))
            let wssServer = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
            let quicPort = try await quicServer.listen(port: 0)
            let wssPort = try await wssServer.listen(port: 0)
            defer {
                Task {
                    await quicServer.stop()
                    await wssServer.stop()
                }
            }
            let acceptedControlCount = Mutex(0)
            await arbiter.setFrameHandler { _, action, _ in
                if case .acceptControl = action {
                    acceptedControlCount.withLock { $0 += 1 }
                }
            }

            let v2Hello = try WireFrame(
                channel: .control,
                payload: ControlMessage.hello(
                    HelloPayload(protocolVersion: 2, deviceName: "Beta", supportsHEVC: true)
                ).encode()
            )
            for oldHello in try [makeRawV1HelloWireFrame(), v2Hello] {
                let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
                _ = try await quicClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
                try await quicClient.sendFrame(oldHello)
                try await waitUntilIntegrationCondition { await arbiter.activeSessionID == nil }
                await quicClient.close()

                let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
                let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
                _ = try await wssClient.connect(endpoint: wssEndpoint, hostPublicKey: hostKey.publicKey)
                try await wssClient.sendFrame(oldHello)
                try await waitUntilIntegrationCondition { await arbiter.activeSessionID == nil }
                await wssClient.close()
            }

            #expect(acceptedControlCount.withLock { $0 } == 0)
        }
    }

    private func makeDisplayFocusIntegrationRig() async throws -> IntegrationDisplayFocusRig {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "iPad", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, defaultInputEnabled: true)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        let displayA = DisplayDescriptor(id: 1, name: "Built-in", width: 1000, height: 500, scaleFactor: 2)
        let displayB = DisplayDescriptor(id: 2, name: "Studio", width: 1000, height: 500, scaleFactor: 2)
        let windowID = try WindowIdentity(windowID: 900, ownerPID: 42, catalogRevision: 1)
        let windowDesc = try WindowDescriptor(
            identity: windowID,
            title: "Notes",
            applicationName: "Notes",
            bundleID: "com.apple.Notes",
            availability: .visible
        )
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: windowDesc,
            windowFrameGlobalPoints: SurfaceRect(x: 200, y: 100, width: 400, height: 200),
            scaleFactor: 2
        )
        let source = IntegrationCaptureSource(displays: [displayA, displayB], windowEntry: windowEntry)
        let coordinator = CaptureSessionCoordinator(
            captureSource: source,
            encoderFactory: { _ in IntegrationVideoEncoder() }
        )
        let injector = IntegrationDisplayInjector()
        let inputEngine = InputEngine(
            injector: injector,
            permissionChecker: IntegrationAlwaysTrustedChecker(),
            sessionSecurityChecker: IntegrationUnlockedSecurityChecker(),
            displayBounds: .defaultBounds
        )
        let context = IntegrationDispatchContext(
            coordinator: coordinator,
            inputEngine: inputEngine,
            displays: [displayA, displayB],
            windowEntry: windowEntry
        )
        await wireDisplayFocusArbiter(arbiter: arbiter, context: context)
        return IntegrationDisplayFocusRig(
            hostKey: hostKey,
            clientKey: clientKey,
            arbiter: arbiter,
            server: server,
            port: port,
            source: source,
            coordinator: coordinator,
            injector: injector,
            windowIdentity: windowID
        )
    }

    private func sendStaleAndValidWindowPointerInputs(
        on client: ClientDualWebSocketTransport,
        injector: IntegrationDisplayInjector
    ) async throws {
        let stale = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.1, normalizedY: 0.1))
            .encode()
        let valid = try SurfaceInput(surfaceRevision: 2, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
            .encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: stale))
        try await client.sendFrame(WireFrame(channel: .input, payload: valid))

        try await waitUntilIntegrationCondition {
            injector.recorded().contains(.mouseMove(x: 400, y: 200))
        }
        let moves = injector.recorded().filter {
            if case .mouseMove = $0 {
                return true
            }
            return false
        }
        #expect(moves == [.mouseMove(x: 400, y: 200)])
    }

    private func wireDisplayFocusArbiter(
        arbiter: HostSessionArbiter,
        context: IntegrationDispatchContext
    ) async {
        await arbiter.setSessionEventHandler { event in
            switch event {
            case let .connected(session):
                await context.inputEngine.activateSession(session.sessionID, inputEnabled: true)
            case .pairingStarted, .pairingFailed, .phoneWentSilent:
                break
            case let .disconnected(sessionID, _, _):
                await context.inputEngine.endSession(sessionID, reason: .disconnect)
                await context.coordinator.stop(ownerID: sessionID)
            }
        }
        await arbiter.setFrameHandler { sessionID, action, host in
            await handleIntegrationAction(action, sessionID: sessionID, host: host, context: context)
        }
    }

    private func handleIntegrationAction(
        _ action: SessionAction,
        sessionID: UUID,
        host: HostSessionArbiter,
        context: IntegrationDispatchContext
    ) async {
        switch action {
        case .acceptControl(.hello):
            await startInitialIntegrationDisplay(sessionID: sessionID, host: host, context: context)
        case let .acceptControl(.focusWindow(requestID, _)):
            await startIntegrationWindowFocus(
                requestID: requestID,
                sessionID: sessionID,
                host: host,
                context: context
            )
        case let .acceptInput(surfaceInput):
            let phase = await host.sessionPhase(for: sessionID) ?? .awaitingHandshake
            try? await context.inputEngine.handleSurfaceInput(surfaceInput, sessionID: sessionID, sessionPhase: phase)
        default:
            break
        }
    }

    private func startInitialIntegrationDisplay(
        sessionID: UUID,
        host: HostSessionArbiter,
        context: IntegrationDispatchContext
    ) async {
        let request = DisplaySurfaceStartRequest(
            ownerID: sessionID,
            displayID: context.displays[0].id,
            isVirtual: false,
            aspect: nil,
            codec: .h264,
            profile: .localNetwork,
            boundsResolver: { _ in DisplayBounds(originX: 0, originY: 0, width: 1000, height: 500) }
        )
        guard let receipt = try? await context.coordinator.startDisplaySurface(
            request,
            inputEngine: context.inputEngine,
            onEncodedPacket: { _ in }
        ) else { return }
        if let welcomeBytes = try? ControlMessage.welcome(
               WelcomePayload(hostName: "Studio", displays: context.displays, inputEnabled: true)
           ).encode(),
           let welcomeFrame = try? WireFrame(channel: .control, payload: welcomeBytes),
           let outcome = try? SurfaceOutcome(
               requestID: nil, surfaceRevision: receipt.token.revision, surface: receipt.surface
           ),
           let surfaceBytes = try? ControlMessage.surfaceChanged(outcome).encode(),
           let surfaceFrame = try? WireFrame(channel: .control, payload: surfaceBytes) {
            try? await host.sendFrame(welcomeFrame, forSession: sessionID)
            try? await host.sendFrame(surfaceFrame, forSession: sessionID)
        }
    }

    private func startIntegrationWindowFocus(
        requestID: UUID,
        sessionID: UUID,
        host: HostSessionArbiter,
        context: IntegrationDispatchContext
    ) async {
        let callbacks = WindowSurfaceCallbacks(
            onWindowInactive: { _, _ in },
            onWindowGeometryChanged: { _, _, _ in }
        )
        let request = WindowSurfaceStartRequest(
            ownerID: sessionID,
            entry: context.windowEntry,
            callbacks: callbacks
        )
        guard let receipt = try? await context.coordinator.startWindowSurface(
                  request,
                  inputEngine: context.inputEngine,
                  onEncodedPacket: { _ in }
              ),
              let outcome = try? SurfaceOutcome(
                  requestID: requestID, surfaceRevision: receipt.token.revision, surface: receipt.surface
              ),
              let bytes = try? ControlMessage.surfaceChanged(outcome).encode(),
              let frame = try? WireFrame(channel: .control, payload: bytes)
        else { return }
        try? await host.sendFrame(frame, forSession: sessionID)
    }

    private func makeRawV1HelloWireFrame() throws -> WireFrame {
        var writer = BinaryWriter()
        writer.writeUInt8(0)
        writer.writeUInt16(1)
        try writer.writeString("Legacy Client", maxBytes: 256)
        writer.writeBool(true)
        return try WireFrame(channel: .control, payload: writer.data)
    }

    private func waitUntilIntegrationCondition(
        timeout: Duration = .seconds(2),
        condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for integration display/focus condition")
    }
#endif
