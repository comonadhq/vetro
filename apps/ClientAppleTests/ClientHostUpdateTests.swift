import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

private actor ScriptedHostUpdateTransport: ClientTransportSession {
    enum ConnectMode: Sendable {
        case welcome(features: ProtocolFeatureSet, inputEnabled: Bool)
        case fail(NetworkAdapterError)
        case revokeDuringWelcome(RevokeSessionReason)
    }

    private let connectMode: ConnectMode
    private var inboundQueue: [WireFrame] = []
    private var inboundWaiters: [CheckedContinuation<WireFrame, Error>] = []
    private var isClosed = false
    private(set) var sentFrames: [WireFrame] = []
    private var holdClose = false
    private(set) var isWaitingInClose = false
    private var closeReleaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        connectMode: ConnectMode = .welcome(features: .v1Baseline, inputEnabled: true),
        holdClose: Bool = false
    ) {
        self.connectMode = connectMode
        self.holdClose = holdClose
    }

    func releaseClose() {
        holdClose = false
        let waiters = closeReleaseWaiters
        closeReleaseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    var sentControlMessages: [ControlMessage] {
        sentFrames.compactMap { frame in
            guard frame.channel == .control else {
                return nil
            }
            return try? ControlMessage.decode(frame.payload)
        }
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123456"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        switch connectMode {
        case .welcome, .revokeDuringWelcome:
            "123456"
        case let .fail(error):
            throw error
        }
    }

    func connect(
        endpoint _: NWEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: "127.0.0.1", port: 47810, hostPublicKey: NoisePrivateKey().publicKey)
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        guard !isClosed else {
            throw .connectionClosed
        }
        sentFrames.append(frame)
        if frame.channel == .control,
           let message = try? ControlMessage.decode(frame.payload),
           case .hello = message {
            switch connectMode {
            case let .welcome(features, inputEnabled):
                let welcome = WelcomePayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    hostName: "Studio Mac",
                    displays: [DisplayDescriptor(
                        id: 1,
                        name: "Studio Display",
                        width: 2560,
                        height: 1440,
                        scaleFactor: 2
                    )],
                    inputEnabled: inputEnabled,
                    features: features
                )
                if let payload = try? ControlMessage.welcome(welcome).encode(),
                   let wire = try? WireFrame(channel: .control, payload: payload) {
                    enqueueInbound(wire)
                }
            case let .revokeDuringWelcome(reason):
                if let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
                   let wire = try? WireFrame(channel: .control, payload: payload) {
                    enqueueInbound(wire)
                }
            case .fail:
                break
            }
        }
    }

    func enqueueControl(_ message: ControlMessage) throws {
        try enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    func enqueueInbound(_ frame: WireFrame) {
        if !inboundWaiters.isEmpty {
            let waiter = inboundWaiters.removeFirst()
            waiter.resume(returning: frame)
        } else {
            inboundQueue.append(frame)
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !inboundQueue.isEmpty {
            return inboundQueue.removeFirst()
        }
        if isClosed {
            throw .connectionClosed
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                if !inboundQueue.isEmpty {
                    continuation.resume(returning: inboundQueue.removeFirst())
                } else if isClosed {
                    continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                } else {
                    inboundWaiters.append(continuation)
                }
            }
        } catch let error as NetworkAdapterError {
            throw error
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        guard !isClosed else {
            return
        }
        isClosed = true
        let waiters = inboundWaiters
        inboundWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(throwing: NetworkAdapterError.connectionClosed)
        }
        if holdClose {
            isWaitingInClose = true
            await withCheckedContinuation { continuation in
                if !holdClose {
                    continuation.resume()
                } else {
                    closeReleaseWaiters.append(continuation)
                }
            }
            isWaitingInClose = false
        }
    }
}

@MainActor
@Suite("Client Remote Mac Update Sheet, Feature Gate, and Auto-Reconnect", .serialized)
struct ClientHostUpdateTests {
    @Test("Mac App Update entry is gated on negotiated hostRemoteUpdate bit")
    func macUpdateGatedOnNegotiatedFeatureBit() async throws {
        let olderFeatures = ProtocolFeatureSet.v1Baseline.subtracting(.hostRemoteUpdate)
        let (legacyStore, _) = try await makeConnectedStore(features: olderFeatures)
        defer { Task { await legacyStore.disconnect(reason: "test complete") } }

        #expect(legacyStore.supportsHostRemoteUpdate == false)
        await legacyStore.openHostUpdateSheet()
        #expect(legacyStore.isHostUpdateSheetPresented == false)

        let (modernStore, _) = try await makeConnectedStore(features: .v1Baseline)
        defer { Task { await modernStore.disconnect(reason: "test complete") } }

        #expect(modernStore.supportsHostRemoteUpdate == true)
        let menuWithUpdate = WorkspaceMacMenuItem.items(
            canControlHostPower: true,
            canControlHostCare: true,
            supportsHostRemoteUpdate: true
        )
        #expect(menuWithUpdate.contains(.macUpdate))
        let menuWithoutUpdate = WorkspaceMacMenuItem.items(
            canControlHostPower: true,
            canControlHostCare: true,
            supportsHostRemoteUpdate: false
        )
        #expect(!menuWithoutUpdate.contains(.macUpdate))
    }

    @Test(
        "Update sheet drives check, install, cancel, and guards [control:client-host-update-sheet]"
    )
    func updateSheetCheckInstallCancelViewOnlyGuardsAndCopy() async throws {
        let (store, transport) = try await makeConnectedStore(features: .v1Baseline)
        defer { Task { await store.disconnect(reason: "test complete") } }

        await store.openHostUpdateSheet()
        #expect(store.isHostUpdateSheetPresented == true)
        #expect(await transport.sentControlMessages.contains(.checkHostUpdate))

        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let next = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let available = try HostUpdateAvailableInfo(available: next, releaseNotesSummary: "Signed reliability fixes.")
        try await transport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .available(available)))
        )
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.hostUpdateState.state == .available(available)
        }

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: false)
        #expect(store.canTriggerHostUpdate == false)
        await store.requestHostUpdateInstall()
        #expect(await !transport.sentControlMessages.contains {
            if case .installHostUpdate = $0 { return true }
            return false
        })

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
        store.activeHostAccessLevel = .readOnlyDueToTierLimit
        #expect(store.canTriggerHostUpdate == false)
        await store.requestHostUpdateInstall()
        #expect(await !transport.sentControlMessages.contains {
            if case .installHostUpdate = $0 { return true }
            return false
        })

        store.activeHostAccessLevel = .fullControl
        #expect(store.canTriggerHostUpdate == true)
        await store.requestHostUpdateInstall()
        #expect(await transport.sentControlMessages.contains(
            .installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000")
        ))

        try await transport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .downloading(progressPercent: 45)))
        )
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.hostUpdateState.state == .downloading(progressPercent: 45)
        }

        await store.cancelHostUpdate()
        #expect(await transport.sentControlMessages.contains(.cancelHostUpdate))

        for reason in HostUpdateFailureReason.allCases {
            let message = String(localized: ClientHostUpdateCopy.failureMessage(for: reason))
            #expect(!message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        let adminMessage = String(localized: ClientHostUpdateCopy.failureMessage(for: .requiresAdminAuth))
        #expect(adminMessage.localizedCaseInsensitiveContains("administrator"))
    }

    @Test(
        "Host relaunch enters auto-reconnect and reconnects [control:client-host-update-reconnect]"
    )
    func hostRelaunchAutoReconnectsAndCancelsCleanly() async throws {
        let initialTransport = ScriptedHostUpdateTransport(connectMode: .welcome(
            features: .v1Baseline,
            inputEnabled: true
        ))
        let restartingTransport = ScriptedHostUpdateTransport(connectMode: .fail(.connectionClosed))
        let updatedTransport = ScriptedHostUpdateTransport(connectMode: .welcome(
            features: .v1Baseline,
            inputEnabled: true
        ))
        let transports = Mutex<[ScriptedHostUpdateTransport]>([initialTransport, restartingTransport, updatedTransport])
        let store = try await makeReconnectStore(
            transportFactory: { _ in
                transports.withLock { queue in
                    queue.isEmpty
                        ? ScriptedHostUpdateTransport(connectMode: .fail(.connectionFailed("offline")))
                        : queue.removeFirst()
                }
            },
            probe: { _, _, _, _ throws(NetworkAdapterError) in 2 },
            failoverConfig: FailoverConfiguration(
                maxCycles: 4,
                baseBackoffSeconds: 0.01,
                maxBackoffSeconds: 0.02,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.5,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            )
        )

        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await initialTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .relaunching(target)))
        )
        try await initialTransport.enqueueControl(.revokeSession(reason: .hostUpdating))

        try await ClientCareTestSupport.waitUntilCareCondition {
            store.connectionState.isConnected && store.hostUpdateState.completionNotice != nil
        }
        #expect(store.failoverStatus == .idle)
        #expect(store.lastErrorMessage == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("Backgrounding or Privacy Lock cancels post-update auto-reconnect cleanly")
    func backgroundingCancelsPostUpdateReconnectCleanly() async throws {
        let initialTransport = ScriptedHostUpdateTransport(connectMode: .welcome(
            features: .v1Baseline,
            inputEnabled: true
        ))
        let deliveredInitial = Mutex(false)
        let store = try await makeReconnectStore(
            transportFactory: { _ in
                let isFirst = deliveredInitial.withLock { delivered -> Bool in
                    guard !delivered else { return false }
                    delivered = true
                    return true
                }
                return isFirst
                    ? initialTransport
                    : ScriptedHostUpdateTransport(connectMode: .fail(.connectionFailed("restarting")))
            },
            probe: { _, _, _, _ throws(NetworkAdapterError) in
                throw .connectionFailed("restarting")
            },
            failoverConfig: FailoverConfiguration(
                maxCycles: 6,
                baseBackoffSeconds: 5.0,
                maxBackoffSeconds: 5.0,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.2,
                connectTimeoutSeconds: 0.2,
                welcomeTimeoutSeconds: 0.2
            )
        )

        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await initialTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .relaunching(target)))
        )
        try await initialTransport.enqueueControl(.revokeSession(reason: .hostUpdating))

        try await ClientCareTestSupport.waitUntilCareCondition {
            if case .reconnectingAfterHostUpdate = store.failoverStatus {
                return true
            }
            return false
        }

        _ = store.applyScenePhaseChangeSynchronously(.background)
        #expect(store.failoverStatus == .idle)
        #expect(store.connectionState == .disconnected)
    }

    @Test("Backgrounding during transport teardown cancels post-update reconnect before it starts")
    func backgroundingDuringTeardownCancelsPostUpdateReconnect() async throws {
        let initialTransport = ScriptedHostUpdateTransport(
            connectMode: .welcome(features: .v1Baseline, inputEnabled: true),
            holdClose: true
        )
        let dialAttempts = Mutex(0)
        let deliveredInitial = Mutex(false)
        let store = try await makeReconnectStore(
            transportFactory: { _ in
                let isFirst = deliveredInitial.withLock { delivered -> Bool in
                    guard !delivered else { return false }
                    delivered = true
                    return true
                }
                if isFirst {
                    return initialTransport
                }
                dialAttempts.withLock { $0 += 1 }
                return ScriptedHostUpdateTransport(connectMode: .fail(.connectionFailed("restarting")))
            },
            probe: { _, _, _, _ throws(NetworkAdapterError) in 2 },
            failoverConfig: FailoverConfiguration(
                maxCycles: 4,
                baseBackoffSeconds: 0.01,
                maxBackoffSeconds: 0.02,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.2,
                connectTimeoutSeconds: 0.2,
                welcomeTimeoutSeconds: 0.2
            )
        )

        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await initialTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .relaunching(target)))
        )
        try await initialTransport.enqueueControl(.revokeSession(reason: .hostUpdating))

        try await ClientCareTestSupport.waitUntilCareCondition {
            await initialTransport.isWaitingInClose
        }
        _ = store.applyScenePhaseChangeSynchronously(.background)
        await initialTransport.releaseClose()
        try await Task.sleep(for: .milliseconds(80))

        #expect(store.failoverStatus == .idle)
        #expect(store.pendingHostUpdateReconnect == nil)
        #expect(dialAttempts.withLock { $0 } == 0)
    }

    @Test("Every host remote update copy key exists in Localizable.xcstrings")
    func hostUpdateKeysExistInStringCatalog() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let catalogURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClientApple/Localizable.xcstrings")
        let localizable = try StringCatalogFile.load(from: catalogURL)
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        var keys = HostUpdateFailureReason.allCases.map { ClientHostUpdateCopy.failureMessage(for: $0).key }
        keys.append(contentsOf: [
            ClientHostUpdateCopy.completionMessage(hostName: "Studio Mac", targetVersion: nil).key,
            ClientHostUpdateCopy.completionMessage(hostName: "Studio Mac", targetVersion: target).key,
            ClientHostUpdateCopy.reconnectExhaustedMessage.key,
            ClientHostUpdateCopy.installButtonHint(canTrigger: true).key,
            ClientHostUpdateCopy.installButtonHint(canTrigger: false).key,
            FailoverStatus.reconnectingAfterHostUpdate(
                hostName: "Studio Mac",
                targetVersion: nil,
                cycle: 1,
                maxCycles: 8
            ).titleText.key,
            FailoverStatus.reconnectingAfterHostUpdate(
                hostName: "Studio Mac",
                targetVersion: "1.0.1",
                cycle: 1,
                maxCycles: 8
            ).titleText.key,
            FailoverStatus.reconnectingAfterHostUpdate(
                hostName: "Studio Mac",
                targetVersion: "1.0.1",
                cycle: 1,
                maxCycles: 8
            ).detailText.key
        ])
        for key in keys {
            #expect(localizable.strings[key] != nil, "Missing Localizable.xcstrings key: \(key)")
        }
    }

    private func makeReconnectStore(
        transportFactory: @escaping QRScannerAdapter.TransportFactory,
        probe: @escaping ConnectionCheckEngine.QUICRouteProber,
        failoverConfig: FailoverConfiguration
    ) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: transportFactory,
            connectionCheckProber: probe,
            networkPathMonitor: nil,
            failoverConfig: failoverConfig
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:47810"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47810))
        try await ClientCareTestSupport.waitUntilCareCondition { store.connectionState.isConnected }
        return store
    }

    private func makeConnectedStore(
        features: ProtocolFeatureSet
    ) async throws -> (WorkspaceStore, ScriptedHostUpdateTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = ScriptedHostUpdateTransport(connectMode: .welcome(features: features, inputEnabled: true))
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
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
        try await ClientCareTestSupport.waitUntilCareCondition { store.connectionState.isConnected }
        return (store, transport)
    }
}
