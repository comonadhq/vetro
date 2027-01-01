import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroClient

@Suite("Client On-Device Dictation, Clipboard Sync, and Mac Shortcut Bar", .serialized)
@MainActor
struct ClientDictationClipboardShortcutTests {
    @Test("Dictation chunks UTF-8 without Return and cancels [control:client-dictation-chunks-and-cancel]")
    func dictationChunksUTF8NoReturnAndCancelsOnViewOnlyBackgroundAndPermissionLoss() async throws {
        let micUsage = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        #expect(micUsage?.isEmpty == false)

        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let backend = FakeDictationBackend()
        let store = try await makeConnectedStore(
            transport: transport,
            dictationBackend: backend,
            pasteboard: FakeClientPasteboard()
        )
        defer { Task { await store.disconnect(reason: "test done") } }
        await deliverReadyDisplaySurface(revision: 3, on: transport, store: store)

        await store.startDictation()
        let session1 = try #require(backend.latestSession)
        #expect(store.dictationState.isActive)
        session1.emit(.volatile("draft text"))
        #expect(await waitUntilCondition { store.dictationState == .listening(volatileText: "draft text") })

        let longEmoji = String(repeating: "hello 🚀 café\r\n", count: 400)
        session1.emit(.finalized(longEmoji))
        let expectedChunks = DictationChunker.chunks(longEmoji)
        #expect(expectedChunks.count >= 2)
        #expect(await waitUntilCondition { await transport.sentInputs.count == expectedChunks.count })
        let sentInputs = await transport.sentInputs
        for (index, surfaceInput) in sentInputs.enumerated() {
            let expectedInput = try SurfaceInput(surfaceRevision: 3, event: .dictatedText(expectedChunks[index]))
            #expect(surfaceInput == expectedInput)
            #expect(expectedChunks[index].utf8.count <= InputEvent.maxDictatedBytes)
            #expect(!expectedChunks[index].unicodeScalars.contains("\r"))
            #expect(!expectedChunks[index].unicodeScalars.contains("\n"))
        }

        try await deliverControl(.setInputEnabled(false), on: transport)
        #expect(await waitUntilCondition { !store.dictationState.isActive && session1.cancelledCount == 1 })
        session1.emit(.finalized("must not send after view-only"))
        await Task.yield()
        #expect(await transport.sentInputs.count == expectedChunks.count)

        try await deliverControl(.setInputEnabled(true), on: transport)
        #expect(await waitUntilCondition { store.isEffectiveInputEnabled })
        await store.startDictation()
        let session2 = try #require(backend.latestSession)
        await store.handleScenePhaseChange(.background)
        #expect(await waitUntilCondition { !store.dictationState.isActive && session2.cancelledCount == 1 })

        await store.handleScenePhaseChange(.active)
        await store.startDictation()
        let session3 = try #require(backend.latestSession)
        session3.emit(.interrupted(.permissionLost))
        #expect(await waitUntilCondition { !store.dictationState.isActive && session3.cancelledCount == 1 })

        backend.setPermission(.microphoneDenied)
        await store.startDictation()
        #expect(!store.dictationState.isActive && backend.totalStarts == 3)
        backend.setPermission(.granted)
        backend.setStartError(.onDeviceAssetUnavailable)
        await store.startDictation()
        #expect(!store.dictationState.isActive && backend.totalStarts == 4)
    }

    @Test("Clipboard syncs, pushes on tap, blocks View-Only [control:client-clipboard-explicit-push-and-viewonly]")
    func clientClipboardAutoReceiveExplicitPushAndViewOnlyBlock() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard(initialText: "from iphone")
        let store = try await makeConnectedStore(transport: transport, pasteboard: pasteboard)
        defer { Task { await store.disconnect(reason: "test done") } }
        #expect(pasteboard.readCount == 0)

        try await deliverControl(
            .clipboardFromHost(generation: 1, revision: 1, text: "ignored while off"),
            on: transport
        )
        #expect(await waitUntilCondition { store.droppedHostClipboardCount == 1 })
        #expect(pasteboard.writeCount == 0 && pasteboard.readCount == 0)

        await store.setClipboardSyncEnabled(true)
        #expect(await waitUntilCondition {
            await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 1))
        })

        try await deliverControl(.clipboardFromHost(generation: 1, revision: 2, text: "synced from mac"), on: transport)
        #expect(await waitUntilCondition { pasteboard.writtenValues == ["synced from mac"] })
        #expect(pasteboard.readCount == 0)

        try await deliverControl(.clipboardFromHost(generation: 1, revision: 2, text: "duplicate rev"), on: transport)
        #expect(await waitUntilCondition { store.droppedHostClipboardCount == 2 })
        #expect(pasteboard.writeCount == 1)

        pasteboard.setLocalValueForTest("explicit tap text")
        await store.pushClipboardToHost()
        #expect(pasteboard.readCount == 1)
        let validPushID = try #require(await firstClipboardPushID(matching: "explicit tap text", on: transport))

        try await deliverControl(.clipboardPushResult(requestID: validPushID, .applied), on: transport)
        #expect(await waitUntilCondition { store.clipboardPushStatus == .applied })

        try await deliverControl(.setInputEnabled(false), on: transport)
        #expect(await waitUntilCondition { !store.isEffectiveInputEnabled })
        let pushesBefore = await clipboardPushCount(on: transport)
        await store.pushClipboardToHost()
        #expect(store.clipboardPushStatus == .blockedViewOnly && pasteboard.readCount == 1)
        #expect(await clipboardPushCount(on: transport) == pushesBefore)
    }

    @Test(
        "Privacy Lock drops Host clipboard updates with zero queued items [control:client-clipboard-privacy-lock-drops]"
    )
    func privacyLockDropsHostClipboardAndQueuesNothingForUnlock() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard()
        let lockController = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        lockController.enableLock()
        let store = try await makeConnectedStore(
            transport: transport,
            pasteboard: pasteboard,
            faceIDLockController: lockController
        )
        defer { Task { await store.disconnect(reason: "test done") } }

        await store.setClipboardSyncEnabled(true)
        await store.handleScenePhaseChange(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        let lockedClip1 = try WireFrame(
            channel: .control,
            payload: ControlMessage.clipboardFromHost(generation: 1, revision: 1, text: "secret 1").encode()
        )
        let lockedClip2 = try WireFrame(
            channel: .control,
            payload: ControlMessage.clipboardFromHost(generation: 1, revision: 2, text: "secret 2").encode()
        )
        await transport.deliverInbound(lockedClip1)
        await transport.deliverInbound(lockedClip2)
        #expect(await waitUntilCondition { store.droppedHostClipboardCount == 2 })
        #expect(pasteboard.writeCount == 0)

        await store.handleScenePhaseChange(.active)
        let unlocked = await store.unlockWithFaceID()
        #expect(unlocked)
        #expect(await waitUntilCondition {
            await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 2))
        })
        #expect(pasteboard.writeCount == 0)

        let postUnlockClip = try WireFrame(
            channel: .control,
            payload: ControlMessage.clipboardFromHost(generation: 2, revision: 1, text: "post unlock").encode()
        )
        await transport.deliverInbound(postUnlockClip)
        #expect(await waitUntilCondition { pasteboard.writtenValues == ["post unlock"] })
    }

    @Test("Shortcut presets switch and gate keys [control:client-shortcut-presets-and-surface-gate]")
    func clientSwitchesShortcutPresetsAndDispatchesThroughSurfaceToken() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let store = try await makeConnectedStore(transport: transport)
        defer { Task { await store.disconnect(reason: "test done") } }

        let cases: [(String?, ShortcutPreset)] = [
            ("com.apple.Terminal", .terminal),
            (nil, .universal)
        ]

        for (rawBundle, expected) in cases {
            let bundle = try rawBundle.map { try FrontmostAppBundleID($0) }
            let frame = try WireFrame(channel: .control, payload: ControlMessage.frontmostApp(bundle).encode())
            await transport.deliverInbound(frame)
            #expect(await waitUntilCondition { store.activeShortcutPreset == expected })
        }

        let xcodeFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.frontmostApp(FrontmostAppBundleID("com.apple.dt.Xcode")).encode()
        )
        await transport.deliverInbound(xcodeFrame)
        #expect(await waitUntilCondition { store.activeShortcutPreset == .xcode })

        await store.triggerShortcut(.quickOpen)
        #expect(await transport.sentInputs.isEmpty)

        await deliverReadyDisplaySurface(revision: 7, on: transport, store: store)
        store.toggleOnScreenModifier(.option)
        await store.triggerShortcut(.quickOpen)

        #expect(await waitUntilCondition { await transport.sentInputs.count == 2 })
        let sent = await transport.sentInputs
        let expectedShortcut = try [
            InputEvent.key(scancode: 0x1F, isDown: true, modifiers: [.command, .shift], names: .usLabel),
            .key(scancode: 0x1F, isDown: false, modifiers: [], names: .usLabel)
        ].map { try SurfaceInput(surfaceRevision: 7, event: $0) }
        #expect(sent == expectedShortcut)
        #expect(store.keyboardForwarder.onScreenModifiers.isEmpty)

        let viewOnlyFrame = try WireFrame(channel: .control, payload: ControlMessage.setInputEnabled(false).encode())
        await transport.deliverInbound(viewOnlyFrame)
        #expect(await waitUntilCondition { !store.isEffectiveInputEnabled })
        await store.triggerShortcut(.build)
        #expect(await transport.sentInputs.count == 2)
    }

    @Test("View-Only cancellation during asset preparation never opens microphone")
    func cancellingDictationDuringAssetPreparationNeverOpensMicrophone() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let backend = FakeDictationBackend()
        let store = try await makeConnectedStore(
            transport: transport,
            dictationBackend: backend,
            pasteboard: FakeClientPasteboard()
        )
        defer { Task { await store.disconnect(reason: "test done") } }
        await deliverReadyDisplaySurface(revision: 3, on: transport, store: store)

        backend.suspendNextStartDuringPreparation()
        let startTask = Task { await store.startDictation() }
        await backend.waitUntilPreparationEntered()

        try await deliverControl(.setInputEnabled(false), on: transport)
        #expect(await waitUntilCondition { !store.isEffectiveInputEnabled && !store.dictationState.isActive })

        backend.resumePreparation()
        await startTask.value

        #expect(backend.openedMicrophoneCount == 0)
        #expect(!store.dictationState.isActive)
    }

    @Test("Delayed pre-lock Host clipboard frame delivered after unlock is dropped")
    func delayedPreLockClipboardFrameDeliveredAfterUnlockIsDropped() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard()
        let lockController = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        lockController.enableLock()
        let store = try await makeConnectedStore(
            transport: transport,
            pasteboard: pasteboard,
            faceIDLockController: lockController
        )
        defer { Task { await store.disconnect(reason: "test done") } }

        await store.setClipboardSyncEnabled(true)
        try await deliverControl(.clipboardFromHost(generation: 1, revision: 1, text: "before lock"), on: transport)
        #expect(await waitUntilCondition { pasteboard.writtenValues == ["before lock"] })

        await store.handleScenePhaseChange(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        await store.handleScenePhaseChange(.active)
        #expect(await store.unlockWithFaceID())
        #expect(await waitUntilCondition {
            await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 2))
        })

        try await deliverControl(
            .clipboardFromHost(generation: 1, revision: 2, text: "delayed secret from pre-lock"),
            on: transport
        )
        #expect(await waitUntilCondition { store.droppedHostClipboardCount == 1 })
        #expect(pasteboard.writtenValues == ["before lock"])

        try await deliverControl(
            .clipboardFromHost(generation: 2, revision: 1, text: "fresh after unlock"),
            on: transport
        )
        #expect(await waitUntilCondition { pasteboard.writtenValues == ["before lock", "fresh after unlock"] })
    }

    @Test("Queued dictation chunk does not send after View-Only cancellation ends")
    func queuedDictationChunkDropsAfterViewOnlyCancellationEnds() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let backend = FakeDictationBackend()
        let store = try await makeConnectedStore(
            transport: transport,
            dictationBackend: backend,
            pasteboard: FakeClientPasteboard()
        )
        defer { Task { await store.disconnect(reason: "test done") } }
        await deliverReadyDisplaySurface(revision: 3, on: transport, store: store)

        await store.startDictation()
        let session = try #require(backend.latestSession)

        await transport.pauseNextInputSend()
        let blockerTask = Task { await store.triggerShortcut(.copy) }
        await transport.waitUntilInputSendPaused()

        let queueGenerationBefore = store.sendQueueGeneration
        session.emit(.finalized("stale queued dictation"))
        #expect(await waitUntilCondition { store.sendQueueGeneration > queueGenerationBefore })

        try await deliverControl(.setInputEnabled(false), on: transport)
        #expect(await waitUntilCondition { !store.isEffectiveInputEnabled && !store.dictationState.isActive })

        try await deliverControl(.setInputEnabled(true), on: transport)
        #expect(await waitUntilCondition { store.isEffectiveInputEnabled })

        await transport.resumePausedInputSend()
        await blockerTask.value
        await store.sendQueueTail?.value

        let sentDictation = await transport.sentInputs.filter {
            if case .dictatedText = $0.event {
                return true
            }
            return false
        }
        #expect(sentDictation.isEmpty)
    }

    @Test("Audio session coordinator keeps playback and recording coordinated")
    func sharedAudioSessionCoordinatorCoordinatesPlaybackAndRecording() throws {
        let applier = RecordingAudioSessionModeApplier()
        let coordinator = ClientAudioSessionCoordinator(applier: applier)
        let playbackSession = SystemAudioSessionController(coordinator: coordinator)

        try playbackSession.activate()
        let firstLease = try coordinator.acquireRecordingLease()
        coordinator.releaseRecordingLease(firstLease)
        #expect(coordinator.currentMode == .playback)
        #expect(applier.appliedModes == [.playback, .playAndRecord, .playback])

        playbackSession.deactivate()
        #expect(coordinator.currentMode == .inactive)

        let secondLease = try coordinator.acquireRecordingLease()
        try playbackSession.activate()
        #expect(coordinator.currentMode == .playAndRecord)
        playbackSession.deactivate()
        #expect(coordinator.currentMode == .playAndRecord)
        coordinator.releaseRecordingLease(secondLease)
        #expect(coordinator.currentMode == .inactive)
        #expect(applier.appliedModes == [.playback, .playAndRecord, .playback, .inactive, .playAndRecord, .inactive])
    }
}

extension ClientDictationClipboardShortcutTests {
    @Test("Legacy password block stops push while Mac prompts allow explicit push and drop Mac clipboard")
    func secureFieldLeavesClipboardAlone() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard(initialText: "sample")
        let store = try await makeConnectedStore(transport: transport, pasteboard: pasteboard)
        defer { Task { await store.disconnect(reason: "test done") } }
        await store.setClipboardSyncEnabled(true)

        store.handleIncomingInputBlock(.passwordField)
        await store.pushClipboardToHost()
        #expect(pasteboard.readCount == 0)
        #expect(await clipboardPushCount(on: transport) == 0)

        store.handleIncomingInputBlock(nil)
        store.handleIncomingMacPrompt(.touchID)
        try await deliverControl(.clipboardFromHost(generation: 1, revision: 1, text: "mac secret"), on: transport)
        #expect(await waitUntilCondition { store.droppedHostClipboardCount == 1 })
        #expect(pasteboard.writeCount == 0)

        await store.pushClipboardToHost()
        #expect(pasteboard.readCount == 1)
        #expect(await clipboardPushCount(on: transport) == 1)

        store.handleIncomingMacPrompt(nil)
        try await deliverControl(.clipboardFromHost(generation: 1, revision: 2, text: "after prompt"), on: transport)
        #expect(await waitUntilCondition { pasteboard.writtenValues == ["after prompt"] })
    }
}

private extension ClientDictationClipboardShortcutTests {
    func makeConnectedStore(
        transport: ProductivityTransportDouble,
        dictationBackend: (any OnDeviceDictationBackend)? = nil,
        pasteboard: (any ClientPasteboardAccessing)? = nil,
        faceIDLockController: FaceIDLockController = FaceIDLockController()
    ) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostKey = NoisePrivateKey()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:7443"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()),
            faceIDLockController: faceIDLockController,
            enableBonjour: false,
            transportFactory: { _ in transport },
            audioController: ClientAudioController(decoder: StubAudioDecoder(), sink: RecordingAudioSink()),
            productivityConfig: ClientProductivityConfiguration(
                dictationBackend: dictationBackend,
                pasteboard: pasteboard
            )
        )
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        try await store.connect(to: record)
        #expect(await waitUntilCondition { store.connectionState.isConnected })
        return store
    }

    func deliverReadyDisplaySurface(
        revision: UInt64,
        on transport: ProductivityTransportDouble,
        store: WorkspaceStore
    ) async {
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 640, height: 360, scaleFactor: 2)
        guard let frames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(
            display: display,
            surfaceRevision: revision
        ) else {
            return
        }
        for frame in frames {
            await transport.deliverInbound(frame)
        }
        _ = await waitUntilCondition { store.readyInputSurfaceRevision == revision }
    }

    func deliverControl(_ message: ControlMessage, on transport: ProductivityTransportDouble) async throws {
        let frame = try WireFrame(channel: .control, payload: message.encode())
        await transport.deliverInbound(frame)
    }

    func firstClipboardPushID(matching expected: String, on transport: ProductivityTransportDouble) async -> UUID? {
        await transport.sentControls.compactMap { msg -> UUID? in
            if case let .clipboardPush(id, text) = msg, text == expected {
                return id
            }
            return nil
        }.first
    }

    func clipboardPushCount(on transport: ProductivityTransportDouble) async -> Int {
        await transport.sentControls.count { msg in
            if case .clipboardPush = msg {
                return true
            }
            return false
        }
    }

    func waitUntilCondition(
        timeout: Duration = .seconds(3),
        condition: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return await condition()
    }
}
