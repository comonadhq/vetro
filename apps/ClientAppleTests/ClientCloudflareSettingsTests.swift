import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Connections over Cloudflare", .serialized, .timeLimit(.minutes(1)))
struct ClientCloudflareSettingsTests {
    @Test("Cellular initial connect skips unreachable LAN route and dials Cloudflare Tunnel immediately")
    func cellularInitialDialSkipsLANRouteAndConnectsOverCloudflare() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = try CellularDialRecordingTransport(hostName: "Cloud Mac")
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)

        let host = makeHost(
            "Cloud Mac",
            hex: "e",
            endpoints: ["lan://192.168.1.148:56534", "cf://cloud-mac.example.com"]
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        try await store.connect(to: host)
        #expect(await transport.lanDialCount == 0)
        #expect(await transport.dualWSSDialCount == 1)
        #expect(store.activeTransportRoute == .cloudflareNamedTunnel(hostname: "cloud-mac.example.com"))
        await store.disconnect(reason: "test complete")

        let lanOnlyHost = makeHost("LAN Mac", hex: "f", endpoints: ["lan://192.168.1.148:56534"])
        try await hostStore.saveHost(lanOnlyHost)
        await store.loadPairedHosts()
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            try await store.connect(to: lanOnlyHost)
        }
        #expect(await transport.lanDialCount == 1)
        #expect(await transport.lastLANTimeout == 5.0)
    }

    @Test("Connection Check host-scoped cancel and result filtering isolate concurrent Macs")
    func connectionCheckIsolatesResultsAndCancelByHost() async {
        let probeGate = LifecycleGate()
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                await probeGate.enterAndWait()
                return 42
            },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let hostA = makeHost("Mac A", hex: "1", endpoints: ["cf://mac-a.example.com"])
        let hostB = makeHost("Mac B", hex: "2", endpoints: ["cf://mac-b.example.com"])

        let checkB = Task { @MainActor in
            await store.runConnectionCheck(for: hostB)
        }
        await probeGate.waitUntilEntered()
        store.cancelConnectionCheck(forHostPublicKeyHex: hostA.publicKeyHex)
        await probeGate.release()
        await checkB.value

        #expect(store.diagnosticHost?.publicKeyHex == hostB.publicKeyHex)
        #expect(store.diagnosticResults.count == 1)
        func statuses(of mac: PairedHostRecord) -> [RouteDiagnosticStatus] {
            store.ways(to: mac).rows.flatMap(\.addresses).compactMap(\.status)
        }
        #expect(statuses(of: hostA).isEmpty)
        #expect(statuses(of: hostB) == [.reachable(latencyMs: 42)])
    }

    @Test("Explicit Cloudflare route selection replaces a stuck connecting dial")
    func explicitCloudflareRouteReplacesStuckConnectingAttempt() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let stuckTransport = try CellularDialRecordingTransport(hostName: "Cloud Mac", pauseOnLAN: true)
        let replacementTransport = try CellularDialRecordingTransport(hostName: "Cloud Mac")
        let nextIndex = Mutex(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current -> Int in
                    current += 1
                    return current
                }
                return index == 1 ? stuckTransport : replacementTransport
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 1 },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 1 },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let host = makeHost(
            "Cloud Mac",
            hex: "e",
            endpoints: ["lan://192.168.1.148:56534", "cf://cloud-mac.example.com"]
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        let stuckTask = Task { @MainActor in
            try? await store.connect(to: host)
        }
        await stuckTransport.waitUntilLANDialPaused()
        #expect(store.operationState == .connecting)

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "cloud-mac.example.com")
        try await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        await stuckTask.value

        #expect(await stuckTransport.wasClosed)
        #expect(await replacementTransport.dualWSSDialCount == 1)
        #expect(store.activeTransportRoute == cfRoute)
        for _ in 0 ..< 100 where !store.connectionState.isConnected {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.connectionState.isConnected)
        #expect(store.operationState == .idle)
        await store.disconnect(reason: "test complete")
    }

    @Test("After the unlock, the Client ID is there and the Secret is not [control:cloudflare-lock-keeps-id]")
    func clientIDReturnsAfterTheUnlock() async throws {
        let store = try await privacyStore(with: privacyLock(isOn: false))
        let (id, secret) = ("left.access", "typed-secret")
        for isSecondVisit in [false, true] {
            try await withForm(of: store) { clientID, clientSecret in
                #expect(clientID.text == (isSecondVisit ? id : ""))
                #expect(clientSecret.text?.isEmpty != false)
                type(id, into: clientID)
                type(secret, into: clientSecret)
                try await waitForClientCondition(label: "the typed ID") {
                    store.leftPages.cloudflareClientIDs == ["mac.example.com": id]
                }
            }
        }
        #expect(!String(describing: store.leftPages).contains(secret))
    }

    @Test("After the unlock, an edited Client ID stays with no saved Secret [control:cloudflare-lock-keeps-edit]")
    func editedClientIDReturnsAfterTheUnlock() async throws {
        let store = try await SessionPhone.start().store
        let (saved, edited, secret) = ("saved.access", "edited.access", "saved-secret")
        try await store.saveCloudflareServiceToken(
            clientID: saved, clientSecret: secret, forHostname: "mac.example.com"
        )
        try await withForm(of: store) { clientID, clientSecret in
            #expect(clientID.text == saved && clientSecret.text == secret)
            type(edited, into: clientID)
            try await waitForClientCondition(label: "the edited ID") {
                store.leftPages.cloudflareClientIDs == ["mac.example.com": edited]
            }
        }
        try await withForm(of: store) { clientID, clientSecret in
            #expect(clientID.text == edited)
            #expect(clientSecret.text?.isEmpty != false)
        }
        store.leftPages.cloudflareClientIDs = ["mac.example.com": saved + " "]
        try await withForm(of: store) { clientID, clientSecret in
            #expect(clientID.text == saved && clientSecret.text == secret)
        }
        store.leftPages.cloudflareClientIDs = ["mac.example.com": edited]
        store.leftPages.show(nil)
        try await withForm(of: store) { clientID, clientSecret in
            #expect(clientID.text == saved && clientSecret.text == secret)
        }
    }

    private func withForm(
        of store: WorkspaceStore,
        _ body: @MainActor (_ clientID: UITextField, _ clientSecret: UITextField) async throws -> Void
    ) async throws {
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(
                rootView: CloudflareAuthSheetView(store: store, hostname: "mac.example.com") {}
            )
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(label: "both fields") { fields(in: window).count == 2 }
            try await Task.sleep(for: .milliseconds(300))
            try await body(fields(in: window)[0], fields(in: window)[1])
        }
    }

    private func fields(in view: UIView) -> [UITextField] {
        ((view as? UITextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
    }

    private func type(_ text: String, into field: UITextField) {
        field.becomeFirstResponder()
        field.selectAll(nil)
        field.insertText(text)
    }

    private func makeHost(_ name: String, hex: String, endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: hex, count: 64),
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }
}

private actor CellularDialRecordingTransport: ClientTransportSession {
    private let welcomeFrame: WireFrame
    private let pauseOnLAN: Bool
    private var deliveredWelcome = false
    private var closed = false
    private var lanPauseContinuation: CheckedContinuation<Void, Never>?
    private var receiveContinuation: CheckedContinuation<Void, Never>?
    private var lanEnteredWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var lanDialCount = 0
    private(set) var dualWSSDialCount = 0
    private(set) var lastLANTimeout: TimeInterval?

    var wasClosed: Bool {
        closed
    }

    init(hostName: String, pauseOnLAN: Bool = false) throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let payload = try ControlMessage.welcome(
            WelcomePayload(hostName: hostName, displays: [display], inputEnabled: true)
        ).encode()
        welcomeFrame = try WireFrame(channel: .control, payload: payload)
        self.pauseOnLAN = pauseOnLAN
    }

    func waitUntilLANDialPaused() async {
        if lanDialCount > 0 {
            return
        }
        await withCheckedContinuation { continuation in
            lanEnteredWaiters.append(continuation)
        }
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        lanDialCount += 1
        throw .requestTimedOut
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: "", port: 0, hostPublicKey: NoisePrivateKey().publicKey, timeoutSeconds: 5.0)
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        lanDialCount += 1
        lastLANTimeout = timeoutSeconds
        for waiter in lanEnteredWaiters {
            waiter.resume()
        }
        lanEnteredWaiters.removeAll()
        if pauseOnLAN, !closed {
            await withCheckedContinuation { continuation in
                if closed {
                    continuation.resume()
                } else {
                    lanPauseContinuation = continuation
                }
            }
        }
        throw .requestTimedOut
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        dualWSSDialCount += 1
        return "654321"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !deliveredWelcome, !closed {
            deliveredWelcome = true
            return welcomeFrame
        }
        if !closed {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if closed || Task.isCancelled {
                        continuation.resume()
                    } else {
                        receiveContinuation = continuation
                    }
                }
            } onCancel: {
                Task { await self.wakeReceiver() }
            }
        }
        throw .connectionClosed
    }

    private func wakeReceiver() {
        receiveContinuation?.resume()
        receiveContinuation = nil
    }

    func close() async {
        closed = true
        lanPauseContinuation?.resume()
        lanPauseContinuation = nil
        wakeReceiver()
    }
}
