import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

struct CareAvailableBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .cancelled
    }
}

@MainActor
enum ClientCareTestSupport {
    static func makeConnectedCareStore(
        productivityConfig: ClientProductivityConfiguration = ClientProductivityConfiguration(),
        macUnlockAuthenticator: MacUnlockBiometricAuthenticator = MacUnlockBiometricAuthenticator()
    ) async throws -> (WorkspaceStore, RecordingCareControlTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = RecordingCareControlTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            macUnlockAuthenticator: macUnlockAuthenticator,
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            productivityConfig: productivityConfig
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["127.0.0.1:47810"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47810))
        try await waitUntilCareCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    static func makeConnectedTwoHostCareStore(
        billingClient: CountingStoreKitClient,
        lockController: FaceIDLockController
    ) async throws -> (WorkspaceStore, RecordingCareControlTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = RecordingCareControlTransport()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: adapter,
            faceIDLockController: lockController,
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let host1 = PairedHostRecord(
            hostName: "Primary Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["127.0.0.1:47810"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let host2 = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["127.0.0.1:47811"],
            pairedAtUnixSeconds: 2000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host1)
        _ = try await hostStore.saveHost(host2)
        await store.loadPairedHosts()
        try await store.connect(to: host2, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47811))
        try await waitUntilCareCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    static func makeCleanupPreview(
        requestID: UUID,
        previewID: UUID,
        path: String,
        sizeBytes: UInt64
    ) throws -> CleanupPreviewPayload {
        let entry = try CleanupPreviewEntry(path: path, sizeBytes: sizeBytes, category: .userCaches)
        return try CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: [entry],
            skippedEntries: [],
            totalBytes: sizeBytes,
            omittedEntryCount: 0,
            omittedSkippedCount: 0,
            didHitTimeLimit: false
        )
    }

    static func makeSketchUninstallPreview(requestID: UUID, previewID: UUID) throws -> UninstallPreviewPayload {
        try UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            bundleSizeBytes: 120_000_000,
            preservedData: [.documents, .containers, .caches]
        )
    }

    static func enqueueControl(_ message: ControlMessage, on transport: RecordingCareControlTransport) async throws {
        try await transport.enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    static func sentControlMessages(on transport: RecordingCareControlTransport) async -> [ControlMessage] {
        await transport.sentControlMessages
    }

    static func waitUntilCareCondition(_ predicate: @escaping @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while await !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await predicate())
    }

    static func waitUntilEarlierFramesHandled(
        on transport: RecordingCareControlTransport,
        pingTimestamp: UInt64
    ) async throws {
        try await enqueueControl(.ping(timestampMs: pingTimestamp), on: transport)
        try await waitUntilCareCondition {
            await transport.sentControlMessages.contains(.pong(timestampMs: pingTimestamp))
        }
    }

    static func openCleanupAndQueueConfirm(
        store: WorkspaceStore,
        transport: RecordingCareControlTransport,
        path: String,
        pingTimestamp: UInt64
    ) async throws -> (blocker: Task<Void, Never>, confirm: Task<UUID?, Never>) {
        let req = try #require(await store.openCleanupSheet())
        let previewID = UUID()
        let preview = try makeCleanupPreview(
            requestID: req,
            previewID: previewID,
            path: path,
            sizeBytes: 1024
        )
        try await enqueueControl(.carePreview(.cleanup(preview)), on: transport)
        try await waitUntilCareCondition { store.careState.cleanupPreview?.previewID == previewID }

        await transport.holdNextSend()
        let blocker = Task { await store.sendControlMessage(.ping(timestampMs: pingTimestamp)) }
        try await waitUntilCareCondition { await transport.isHoldingSend }

        let confirm = Task { await store.confirmCleanupPreview(previewID: previewID) }
        await Task.yield()
        return (blocker, confirm)
    }
}

actor RecordingCareControlTransport: ClientTransportSession {
    private(set) var sentControlMessages: [ControlMessage] = []
    private var inboundQueue: [WireFrame] = []
    private var receiveContinuation: CheckedContinuation<WireFrame, any Error>?
    private var initialFramesQueued = false
    private var shouldHoldNextSend = false
    private var shouldFailNextSend = false
    private var sendHoldContinuation: CheckedContinuation<Void, Never>?

    var isHoldingSend: Bool {
        sendHoldContinuation != nil
    }

    func failNextSend() {
        shouldFailNextSend = true
    }

    func holdNextSend() {
        shouldHoldNextSend = true
    }

    func releaseHeldSend() {
        shouldHoldNextSend = false
        sendHoldContinuation?.resume()
        sendHoldContinuation = nil
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "000-000"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "000-000"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "000-000"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if shouldFailNextSend {
            shouldFailNextSend = false
            throw .connectionClosed
        }
        if shouldHoldNextSend {
            shouldHoldNextSend = false
            await withCheckedContinuation { continuation in
                sendHoldContinuation = continuation
            }
        }
        if frame.channel == .control, let msg = try? ControlMessage.decode(frame.payload) {
            sentControlMessages.append(msg)
        }
    }

    func enqueueInbound(_ frame: WireFrame) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: frame)
        } else {
            inboundQueue.append(frame)
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !initialFramesQueued {
            initialFramesQueued = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
            let payload = (try? ControlMessage.welcome(
                WelcomePayload(hostName: "Studio Mac", displays: [display], inputEnabled: true)
            ).encode()) ?? Data()
            if let frame = try? WireFrame(channel: .control, payload: payload) {
                inboundQueue.append(frame)
            }
            if let surfaceFrames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display) {
                inboundQueue.append(contentsOf: surfaceFrames)
            }
        }
        if !inboundQueue.isEmpty {
            return inboundQueue.removeFirst()
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                receiveContinuation = continuation
            }
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }
}
