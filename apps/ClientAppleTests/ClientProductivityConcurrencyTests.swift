import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client B05/S3 Concurrency Hardening", .serialized)
@MainActor
struct ClientProductivityConcurrencyTests {
    @Test("Suspended welcome never activates a clipboard generation after Privacy Lock starts")
    func suspendedWelcomeNeverActivatesClipboardGenerationWhileLocked() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard()
        let lockController = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        lockController.enableLock()

        let (store, record) = try await makePreparedStore(
            transport: transport,
            pasteboard: pasteboard,
            faceIDLockController: lockController,
            initialClipboardSyncEnabled: true
        )
        defer { Task { await store.disconnect(reason: "test done") } }

        await transport.pauseNextClientActivitySend()
        try await store.connect(to: record)
        await transport.waitUntilClientActivitySendPaused()

        let lockTask = store.applyScenePhaseChangeSynchronously(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        await transport.resumePausedClientActivitySend()
        await lockTask?.value
        try await transport.deliverPing(timestampMs: 901)
        #expect(await waitUntilCondition { await transport.sentControls.contains(.pong(timestampMs: 901)) })

        let sentWhileLocked = await transport.sentControls.filter {
            if case .setClipboardSync(enabled: true, generation: _) = $0 {
                return true
            }
            return false
        }
        #expect(sentWhileLocked.isEmpty)
        #expect(store.productivity.activeClipboardSyncGeneration == 0)

        await store.handleScenePhaseChange(.active)
        #expect(await store.unlockWithFaceID())
        #expect(await waitUntilCondition {
            await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 1))
        })
    }

    @Test("Audio flush never reorders a background control after a later foreground resume")
    func audioFlushNeverReordersBackgroundAfterForeground() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard()
        let (store, record) = try await makePreparedStore(
            transport: transport,
            pasteboard: pasteboard,
            initialClipboardSyncEnabled: true
        )
        store.productivity.isAudioEnabled = true
        defer { Task { await store.disconnect(reason: "test done") } }

        try await store.connect(to: record)
        #expect(await waitUntilCondition {
            await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 1))
        })

        await transport.pauseNextAudioFlush()
        let backgroundTask = store.applyScenePhaseChangeSynchronously(.background)
        await transport.waitUntilAudioFlushPaused()

        await store.handleScenePhaseChange(.active)
        await transport.resumePausedAudioFlush()
        await backgroundTask?.value

        let ordered = await transport.sentControls.filter {
            switch $0 {
            case .clientActivity, .setClipboardSync:
                true
            default:
                false
            }
        }
        #expect(Array(ordered.suffix(3)) == [
            .clientActivity(.background),
            .clientActivity(.foreground),
            .setClipboardSync(enabled: true, generation: 2)
        ])
    }

    @Test("Delayed release of a cancelled dictation lease keeps the replacement microphone active")
    func cancelledDictationReleaseDoesNotDisableReplacementRecording() throws {
        let applier = RecordingAudioSessionModeApplier()
        let coordinator = ClientAudioSessionCoordinator(applier: applier)

        let cancelledLease = try coordinator.acquireRecordingLease()
        let replacementLease = try coordinator.acquireRecordingLease()
        coordinator.releaseRecordingLease(cancelledLease)
        coordinator.releaseRecordingLease(cancelledLease)

        #expect(coordinator.currentMode == .playAndRecord)
        #expect(applier.appliedModes == [.playAndRecord])

        coordinator.releaseRecordingLease(replacementLease)
        #expect(coordinator.currentMode == .inactive)
        #expect(applier.appliedModes == [.playAndRecord, .inactive])
    }

    @Test("Privacy Lock during a stalled foreground send drops the queued clipboard enable")
    func privacyLockDuringForegroundSendDropsQueuedClipboardEnable() async throws {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let pasteboard = FakeClientPasteboard()
        let lockController = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        lockController.enableLock()

        let (store, record) = try await makePreparedStore(
            transport: transport,
            pasteboard: pasteboard,
            faceIDLockController: lockController,
            initialClipboardSyncEnabled: true
        )
        defer { Task { await store.disconnect(reason: "test done") } }

        try await store.connect(to: record)
        #expect(await waitUntilCondition {
            await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 1))
        })

        await store.handleScenePhaseChange(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        await store.handleScenePhaseChange(.active)
        await transport.pauseNextClientActivitySend()
        let unlockTask = Task { await store.unlockWithFaceID() }
        await transport.waitUntilClientActivitySendPaused()

        let relockTask = store.applyScenePhaseChangeSynchronously(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        await transport.resumePausedClientActivitySend()
        _ = await unlockTask.value
        await relockTask?.value

        let sentGen2 = await transport.sentControls.contains(.setClipboardSync(enabled: true, generation: 2))
        #expect(!sentGen2)
    }
}

private extension ClientProductivityConcurrencyTests {
    func makePreparedStore(
        transport: ProductivityTransportDouble,
        pasteboard: FakeClientPasteboard,
        faceIDLockController: FaceIDLockController = FaceIDLockController(),
        initialClipboardSyncEnabled: Bool = false
    ) async throws -> (WorkspaceStore, PairedHostRecord) {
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
            productivityConfig: ClientProductivityConfiguration(pasteboard: pasteboard)
        )
        store.productivity.isClipboardSyncEnabled = initialClipboardSyncEnabled
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        return (store, record)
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
