import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client Mac Resources Sheet and Watch Lifecycle Tests")
@MainActor
struct ClientResourceViewTests {
    @Test("Desktop view-only snapshot renders 5 figures with no battery row, and laptop adds battery")
    func desktopAndLaptopResourceMetricsFormatExpectedRows() throws {
        let desktopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 248,
            memoryUsedBytes: 10_737_418_240,
            memoryAvailableBytes: 23_622_320_128,
            memoryTotalBytes: 34_359_738_368,
            diskAvailableBytes: 268_435_456_000,
            diskTotalBytes: 1_073_741_824_000,
            uptimeSeconds: 90060,
            battery: nil
        )
        let desktopRows = ResourceSheetFormatter.metrics(for: desktopSnapshot)
        #expect(desktopRows.count == 5)
        #expect(desktopRows.map(\.id) == ["cpu", "memory-used", "memory-available", "disk-free", "uptime"])
        #expect(desktopRows.first { $0.id == "cpu" }?.value == "24.8%")
        #expect(desktopRows.first { $0.id == "uptime" }?.value == "1d 1h 1m")
        #expect(desktopRows.contains { $0.id == "battery" } == false)

        let laptopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 6_442_450_944,
            memoryAvailableBytes: 10_737_418_240,
            memoryTotalBytes: 17_179_869_184,
            diskAvailableBytes: 107_374_182_400,
            diskTotalBytes: 536_870_912_000,
            uptimeSeconds: 3900,
            battery: HostBatteryState(percent: 76, isCharging: true)
        )
        let laptopRows = ResourceSheetFormatter.metrics(for: laptopSnapshot)
        #expect(laptopRows.count == 6)
        let batteryRow = try #require(laptopRows.first { $0.id == "battery" })
        #expect(batteryRow.value == "76%")
        #expect(batteryRow.subtitle == "Charging")

        let notChargingSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 6_442_450_944,
            memoryAvailableBytes: 10_737_418_240,
            memoryTotalBytes: 17_179_869_184,
            diskAvailableBytes: 107_374_182_400,
            diskTotalBytes: 536_870_912_000,
            uptimeSeconds: 3900,
            battery: HostBatteryState(percent: 100, isCharging: false)
        )
        let fullBatteryRow = try #require(
            ResourceSheetFormatter.metrics(for: notChargingSnapshot).first { $0.id == "battery" }
        )
        #expect(fullBatteryRow.value == "100%")
        #expect(fullBatteryRow.subtitle == nil)
    }

    @Test("Resource sheet toggles watch in view-only and updates [control:client-resource-sheet-watch]")
    func openAndCloseResourceSheetSendsWatchToggleAndReceivesViewOnlySnapshots() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = RecordingResourceControlTransport()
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
            endpoints: ["127.0.0.1:47800"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47800))
        try await waitUntilResourceCondition { store.connectionState.isConnected }
        #expect(store.connectionState.isHostInputEnabled == false)

        await store.openResourceSheet()
        #expect(store.isResourceSheetPresented == true)
        let sentAfterOpen = await transport.sentControlMessages
        #expect(sentAfterOpen.contains(.setResourceWatch(enabled: true)))

        let snapshot = try HostResourceSnapshot(
            cpuUsagePermille: 410,
            memoryUsedBytes: 8_000_000_000,
            memoryAvailableBytes: 8_000_000_000,
            memoryTotalBytes: 16_000_000_000,
            diskAvailableBytes: 200_000_000_000,
            diskTotalBytes: 512_000_000_000,
            uptimeSeconds: 7200,
            battery: nil
        )
        try await transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.resourceSnapshot(snapshot).encode()
        ))
        try await waitUntilResourceCondition { store.latestResourceSnapshot == snapshot }
        #expect(ResourceSheetFormatter.metrics(for: snapshot).count == 5)

        await store.closeResourceSheet()
        #expect(store.isResourceSheetPresented == false)
        let sentAfterClose = await transport.sentControlMessages
        #expect(sentAfterClose.suffix(1) == [.setResourceWatch(enabled: false)])

        await store.disconnect(reason: "test complete")
    }

    private func waitUntilResourceCondition(
        timeout: Duration = .seconds(2),
        _ predicate: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(predicate())
    }
}

private actor RecordingResourceControlTransport: ClientTransportSession {
    private(set) var sentControlMessages: [ControlMessage] = []
    private var inboundQueue: [WireFrame] = []
    private var receiveContinuation: CheckedContinuation<WireFrame, any Error>?
    private var initialFramesQueued = false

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
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "View-Only Mac",
                displays: [display],
                inputEnabled: false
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
