import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Security
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

final class FakeClientKeychainBackend: ClientKeychainBackend, Sendable {
    private struct State {
        var entries: [String: Data] = [:]
        var failServices: Set<String> = []
        var writeCount = 0
        var deleteCount = 0
    }

    private let state = Mutex(State())

    func setFailWrites(forService service: String, shouldFail: Bool) {
        state.withLock {
            if shouldFail {
                $0.failServices.insert(service)
            } else {
                $0.failServices.remove(service)
            }
        }
    }

    func entryCount() -> Int {
        state.withLock { $0.entries.count }
    }

    func contains(service: String, account: String) -> Bool {
        state.withLock { $0.entries["\(service)::\(account)"] != nil }
    }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        state.withLock { $0.entries["\(service)::\(account)"] }
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        let shouldFail = state.withLock { current -> Bool in
            current.writeCount += 1
            if current.failServices.contains(service) {
                return true
            }
            current.entries["\(service)::\(account)"] = data
            return false
        }
        if shouldFail {
            throw .writeFailed("injected write failure for \(service)")
        }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        state.withLock {
            $0.deleteCount += 1
            _ = $0.entries.removeValue(forKey: "\(service)::\(account)")
        }
    }
}

actor FakePairingTransport: ClientTransportSession {
    struct RecordedPairCall: Equatable, Sendable {
        let host: String
        let port: UInt16
        let hostPublicKey: NoisePublicKey
        let preSharedKey: NoisePreSharedKey
        let clientName: String
    }

    private(set) var pairCalls: [RecordedPairCall] = []
    private(set) var closeCount = 0
    private var sasToReturn: String
    private var pairError: NetworkAdapterError?

    init(sasToReturn: String = "482-917", pairError: NetworkAdapterError? = nil) {
        self.sasToReturn = sasToReturn
        self.pairError = pairError
    }

    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        pairCalls.append(
            RecordedPairCall(
                host: parameters.host,
                port: parameters.port,
                hostPublicKey: parameters.hostPublicKey,
                preSharedKey: parameters.preSharedKey,
                clientName: parameters.clientName
            )
        )
        if let onProvisionalSAS {
            await onProvisionalSAS(sasToReturn)
        }
        if let pairError {
            throw pairError
        }
        return sasToReturn
    }

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        _ = (endpoint, hostPublicKey)
        return sasToReturn
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        _ = (host, port, hostPublicKey)
        return sasToReturn
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        _ = frame
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        throw .connectionClosed
    }

    func close() async {
        closeCount += 1
    }
}

@Suite("Client Pairing and Device-Only Keychain")
struct ClientPairingTests {
    @Test("QR URI pairing connects, persists host to device-only Keychain, and reloads cleanly")
    func qrPairingPersistsHostRecord() async throws {
        let backend = FakeClientKeychainBackend()
        let identityStore = ClientIdentityStore(backend: backend)
        let hostStore = PairedHostStore(backend: backend)
        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let payload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.42:54321", "lan://[fe80::1]:54321"],
            hostName: "Alex Mac Studio"
        )
        let transport = FakePairingTransport(sasToReturn: "111-222")
        let adapter = QRScannerAdapter()
        let context = PairingExecutionContext(
            hostStore: hostStore,
            identityStore: identityStore,
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: { _ in .free(.included) },
            transportFactory: { _ in transport }
        )

        let parsed = try QRScannerAdapter.parseQRURI(payload.encodeURI(), nowUnixSeconds: 1500)
        let record = try await adapter.pairHost(request: .qr(parsed), context: context)

        #expect(record.hostName == "Alex Mac Studio")
        #expect(record.publicKeyHex == hostKey.hexString)
        #expect(record.endpoints == ["lan://192.168.1.42:54321", "lan://[fe80::1]:54321"])
        #expect(try await hostStore.loadHosts() == [record])
        #expect(await transport.pairCalls.count == 1)
        #expect(await transport.pairCalls.first?.host == "192.168.1.42")
        #expect(await transport.pairCalls.first?.port == 54321)

        #expect(
            SystemClientKeychainBackend.accessibilityAttributeName
                == (kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        )
    }

    @Test("Manual pairing validates IPv6 endpoints, emits provisional SAS, and persists host")
    func manualPairingEmitsProvisionalSASAndSavesHost() async throws {
        let backend = FakeClientKeychainBackend()
        let identityStore = ClientIdentityStore(backend: backend)
        let hostStore = PairedHostStore(backend: backend)
        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let input = ManualPairingInput(
            hostAddress: " [fe80::24] ",
            portString: "55100",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "Studio Mini"
        )
        let parsed = try QRScannerAdapter.parseManualInput(input)
        let transport = FakePairingTransport(sasToReturn: "654-321")
        let seenSAS = Mutex<String?>(nil)
        let adapter = QRScannerAdapter()
        let context = PairingExecutionContext(
            hostStore: hostStore,
            identityStore: identityStore,
            clientName: "Alex iPad",
            nowUnixSeconds: 1700,
            hostAllowance: { _ in .free(.included) },
            transportFactory: { _ in transport }
        )

        let record = try await adapter.pairHost(
            request: .manual(parsed),
            context: context,
            onProvisionalSAS: { sas in
                seenSAS.withLock { $0 = sas }
            }
        )

        #expect(seenSAS.withLock { $0 } == "654-321")
        #expect(record.endpoints == ["lan://[fe80::24]:55100"])
        #expect(try await hostStore.loadHosts() == [record])
        #expect(await transport.pairCalls.first?.host == "fe80::24")
        #expect(await transport.pairCalls.first?.port == 55100)
    }

    @Test("Expired QR and invalid manual pairing inputs fail before touching Keychain")
    func invalidInputsFailWithoutPersisting() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let expiredPayload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 1000,
            endpoints: ["lan://127.0.0.1:50000"],
            hostName: "Expired Mac"
        )

        #expect(throws: ClientPairingError.expiredPayload) {
            _ = try QRScannerAdapter.parseQRURI(expiredPayload.encodeURI(), nowUnixSeconds: 1000)
        }

        let badEndpointPayload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: ["http://127.0.0.1:50000"],
            hostName: "Bad Endpoint Mac"
        )
        let backend = FakeClientKeychainBackend()
        let adapter = QRScannerAdapter()
        let context = PairingExecutionContext(
            hostStore: PairedHostStore(backend: backend),
            identityStore: ClientIdentityStore(backend: backend),
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: { _ in .free(.included) },
            transportFactory: { _ in FakePairingTransport() }
        )
        await #expect(throws: ClientPairingError.self) {
            _ = try await adapter.pairHost(request: .qr(badEndpointPayload), context: context)
        }
        #expect(backend.entryCount() == 0)

        let badPortInput = ManualPairingInput(
            hostAddress: "192.168.1.5",
            portString: "0",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "Bad Port Mac"
        )
        #expect(throws: ClientPairingError.invalidManualInput("Port must be between 1 and 65535.")) {
            _ = try QRScannerAdapter.parseManualInput(badPortInput)
        }
    }

    @Test(
        "Keychain write failure rolls back pairing and identity [control:client-pairing-keychain-rollback]"
    )
    func failedKeychainWriteRollsBackPairingAndIdentity() async throws {
        let backend = FakeClientKeychainBackend()
        backend.setFailWrites(forService: PairedHostStore.defaultService, shouldFail: true)
        let identityStore = ClientIdentityStore(backend: backend)
        let hostStore = PairedHostStore(backend: backend)
        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let payload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: ["127.0.0.1:54321"],
            hostName: "Rollback Mac"
        )
        let transport = FakePairingTransport(sasToReturn: "999-000")
        let adapter = QRScannerAdapter()
        let context = PairingExecutionContext(
            hostStore: hostStore,
            identityStore: identityStore,
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: { _ in .free(.included) },
            transportFactory: { _ in transport }
        )

        await #expect(
            throws: ClientPairingError.persistenceFailed(
                "injected write failure for \(PairedHostStore.defaultService)"
            )
        ) {
            _ = try await adapter.pairHost(request: .qr(payload), context: context)
        }

        #expect(await transport.closeCount == 1)
        #expect(try await hostStore.loadHosts().isEmpty)
        let hasIdentity = backend.contains(
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        #expect(hasIdentity == false)
        #expect(backend.entryCount() == 0)
    }

    @Test("Pairing checks the payload Host: the included Host pairs over the tailnet and an extra Host does not")
    func pairingAppliesTheRouteRuleToThePayloadHost() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let payload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: [studioTailnetEndpoint],
            hostName: "Studio Mac"
        )
        let askedHosts = Mutex<Set<String>>([])
        let transport = FakePairingTransport(sasToReturn: "111-222")

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(payload),
                context: Self.tailnetPairingContext(transport: transport) { key in
                    askedHosts.withLock { _ = $0.insert(key.hexString) }
                    return .free(.extra)
                }
            )
        }
        #expect(await transport.pairCalls.isEmpty)

        let record = try await QRScannerAdapter().pairHost(
            request: .qr(payload),
            context: Self.tailnetPairingContext(transport: transport) { key in
                askedHosts.withLock { _ = $0.insert(key.hexString) }
                return .free(.included)
            }
        )
        #expect(await transport.pairCalls.map(\.host) == ["100.80.0.10"])
        #expect(record.endpoints == [studioTailnetEndpoint])
        #expect(askedHosts.withLock { $0 } == [hostKey.hexString])
    }

    @Test("A lapse after the pairing plan stops each tailnet and Cloudflare pairing dial with 0 transports")
    func lapseAfterThePlanStopsEachRemotePairingDial() async throws {
        let payload = try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: [studioTailnetEndpoint, "cf://mac.example.com"],
            hostName: "Studio Mac"
        )
        let allowanceReads = Mutex(0)
        let startedTransports = Mutex(0)
        let backend = FakeClientKeychainBackend()
        let context = PairingExecutionContext(
            hostStore: PairedHostStore(backend: backend),
            identityStore: ClientIdentityStore(backend: backend),
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: { _ in
                allowanceReads.withLock { reads in
                    defer { reads += 1 }
                    return reads == 0 ? .personal : .free(.extra)
                }
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.0.10", port: 54321),
            transportFactory: { _ in
                startedTransports.withLock { $0 += 1 }
                return FakePairingTransport()
            }
        )

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            _ = try await QRScannerAdapter().pairHost(request: .qr(payload), context: context)
        }
        #expect(allowanceReads.withLock { $0 } == 3)
        #expect(startedTransports.withLock { $0 } == 0)
    }

    static func tailnetPairingContext(
        transport: any ClientTransportSession,
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = fixedTailnetDialEndpoint(
            host: "100.80.0.10",
            port: 54321
        ),
        hostAllowance: @escaping @Sendable (NoisePublicKey) async -> HostAllowance
    ) -> PairingExecutionContext {
        let backend = FakeClientKeychainBackend()
        return PairingExecutionContext(
            hostStore: PairedHostStore(backend: backend),
            identityStore: ClientIdentityStore(backend: backend),
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: hostAllowance,
            tailnetDialEndpoint: tailnetDialEndpoint,
            transportFactory: { _ in transport }
        )
    }

    @Test("SystemClientKeychainBackend saves, reloads, and deletes paired host records on iOS Simulator")
    func systemKeychainSavesReloadsAndDeletes() async throws {
        let uniqueService = "uk.co.comonad.vetro.client.tests.\(UUID().uuidString)"
        let store = PairedHostStore(backend: SystemClientKeychainBackend(), service: uniqueService)
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Simulator Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["192.168.1.20:54321"],
            pairedAtUnixSeconds: 1800,
            lastConnectedAtUnixSeconds: nil
        )

        try await store.saveHost(record)
        let reloaded = PairedHostStore(backend: SystemClientKeychainBackend(), service: uniqueService)
        #expect(try await reloaded.loadHosts() == [record])

        try await reloaded.removeHost(publicKeyHex: hostKey.hexString)
        #expect(try await reloaded.loadHosts().isEmpty)
    }
}
