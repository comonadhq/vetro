import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension WireFrame {
    static func control(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }
}

@MainActor
struct SessionEndHarness {
    let store: WorkspaceStore
    let transport: ScriptedFailoverTransport
    let host: PairedHostRecord
    let widgets: WidgetSnapshotStore
    let lock: FaceIDLockController
    let probeFailure: AtomicBox<NetworkAdapterError?>
    let connectFailure: AtomicBox<NetworkAdapterError?>
    let framesBeforeWelcome: AtomicBox<[WireFrame]>
    let transports: AtomicBox<[ScriptedFailoverTransport]>

    var widgetPowerState: WidgetHostPowerState? {
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        return widgets.loadRecovering().hosts.first { $0.id == hostID }?.powerState
    }

    static func make(
        maxCycles: Int = 2,
        closeGate: FailoverStepGate? = nil,
        failedCloseGate: FailoverStepGate? = nil,
        failedDialGate: FailoverStepGate? = nil,
        betweenTries: FailoverStepGate? = nil
    ) async throws -> SessionEndHarness {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let host = makeHost()
        _ = try await hostStore.saveHost(host)
        let widgets = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        let probeFailure = AtomicBox<NetworkAdapterError?>(nil)
        let connectFailure = AtomicBox<NetworkAdapterError?>(nil)
        let framesBeforeWelcome = AtomicBox<[WireFrame]>([])
        let transports = AtomicBox<[ScriptedFailoverTransport]>([])
        let lock = FaceIDLockController(
            authPort: CareAvailableBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: lock,
            enableBonjour: false,
            transportFactory: { _ in
                let behavior = connectFailure.get().map { failure in
                    failedDialGate
                        .map { ScriptedFailoverTransport.ConnectBehavior.failAfter($0, failure) } ?? .fail(failure)
                }
                let gate = transports.get().isEmpty ? closeGate : nil
                let transport = ScriptedFailoverTransport(
                    behaviorByTarget: ["192.168.1.40:54321": behavior ?? .succeed(welcomeHost: "Studio Mac")],
                    inboundFrames: framesBeforeWelcome.get(),
                    closeGate: behavior == nil ? gate : failedCloseGate
                )
                transports.modify { $0.append(transport) }
                return transport
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                if let failure = probeFailure.get() {
                    throw failure
                }
                return 3
            },
            networkPathMonitor: nil,
            failoverConfig: tries(maxCycles: maxCycles, gate: betweenTries),
            widgetSnapshotStore: widgets
        )
        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { true }
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "192.168.1.40", port: 54321))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        return try SessionEndHarness(
            store: store,
            transport: #require(transports.get().last),
            host: host,
            widgets: widgets,
            lock: lock,
            probeFailure: probeFailure,
            connectFailure: connectFailure,
            framesBeforeWelcome: framesBeforeWelcome,
            transports: transports
        )
    }

    private static func tries(maxCycles: Int, gate: FailoverStepGate?) -> FailoverConfiguration {
        makeFastFailoverConfig(maxCycles: maxCycles, staggerDelay: .milliseconds(1)) { pause in
            if let gate {
                await gate.enterAndWait()
            } else {
                try await Task.sleep(for: pause)
            }
        }
    }

    static func makeHost(
        name: String = "Studio Mac",
        endpoint: String = "lan://192.168.1.40:54321",
        wakeMACAddresses: [String] = ["02:11:22:33:44:55"]
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [endpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: wakeMACAddresses
        )
    }

    func pairAnother(_ record: PairedHostRecord) async throws {
        _ = try await store.hostStore.saveHost(record)
        await store.loadPairedHosts()
    }

    func tapRow(failingWith failure: NetworkAdapterError) async throws {
        connectFailure.set(failure)
        let dials = transports.get().count
        store.openMac(host)
        try await waitUntilFailoverCondition {
            transports.get().count > dials && store.operationState == .idle
        }
    }

    func disconnect() async {
        await store.disconnect(reason: "test complete")
    }
}
