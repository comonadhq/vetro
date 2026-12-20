import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("Client Wake-on-LAN End-to-End and Intents", .serialized)
@MainActor
struct ClientWakeOnLANTests {
    @Test(
        "PairedHostRecord persists QR and Session MACs in Keychain only [control:wake-on-lan-intents]"
    )
    func pairedHostMACPersistenceAndZeroWidgetLeak() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let legacyJSON = """
        {"hostName":"Studio Mac","publicKeyHex":"\(hostKey.hexString)","endpoints":["lan://192.168.1.20:51234"],
        "pairedAtUnixSeconds":1000,"lastConnectedAtUnixSeconds":1200}
        """
        let decodedLegacy = try JSONDecoder().decode(PairedHostRecord.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.wakeMACAddresses.isEmpty)

        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        let qrMAC = "02:aa:bb:cc:dd:01"
        let sessionMAC = try MACAddress(parsing: "a4:83:e7:01:02:03")

        let savedFromQR = try await pairWithMAC(
            hostKey: hostKey,
            mac: qrMAC,
            hostStore: hostStore,
            identityStore: identityStore
        )
        #expect(savedFromQR.wakeMACAddresses == [qrMAC])

        let reSavedWithoutMAC = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.20:51234"],
                pairedAtUnixSeconds: 1_900_000_100,
                lastConnectedAtUnixSeconds: 1_900_000_100
            )
        )
        #expect(reSavedWithoutMAC.wakeMACAddresses == [qrMAC])

        let snapshotBackend = InMemoryWidgetSnapshotBackend()
        let transport = ScriptedHostUpdateTransport()
        let store = makeStore(
            keychain: keychain,
            snapshotStore: WidgetSnapshotStore(backend: snapshotBackend),
            transportFactory: { _ in transport }
        )
        await store.loadPairedHosts()
        try await store.connect(to: reSavedWithoutMAC)
        try await waitUntil { store.connectionState.isConnected }
        try await transport.enqueueControl(.hostWakeInfo(HostWakeInfo(macAddresses: [sessionMAC])))
        try await waitUntil { store.pairedHosts.first?.wakeMACAddresses == [sessionMAC.canonicalString, qrMAC] }

        let persisted = try await hostStore.loadHosts()
        #expect(persisted.first?.wakeMACAddresses == [sessionMAC.canonicalString, qrMAC])
        let snapshotText = String(
            data: snapshotBackend.rawData(forKey: WidgetSnapshotStore.storageKey) ?? Data(),
            encoding: .utf8
        ) ?? ""
        #expect(!snapshotText.contains(sessionMAC.canonicalString))
        #expect(!snapshotText.contains(qrMAC))
        #expect(!snapshotText.contains(hostKey.hexString))
    }

    @Test("WakeOnLANEntitlementChecker parses mobileprovision and Info.plist flags strictly")
    func entitlementCheckerParsesProfilesAndFlags() {
        let grantedPlist = """
        CMS_PREFIX<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.developer.networking.multicast</key><true/>
        </dict></dict></plist>CMS_SUFFIX
        """
        let deniedPlist = grantedPlist.replacingOccurrences(of: "<true/>", with: "<false/>")
        let integerPlist = grantedPlist.replacingOccurrences(of: "<true/>", with: "<integer>1</integer>")
        let absentKeyPlist = grantedPlist.replacingOccurrences(
            of: "com.apple.developer.networking.multicast",
            with: "com.apple.security.application-groups"
        )
        let parse = WakeOnLANEntitlementChecker.parseProvisioningProfileMulticastEntitlement(from:)
        #expect(parse(Data(grantedPlist.utf8)))
        #expect(!parse(Data(deniedPlist.utf8)))
        #expect(!parse(Data(integerPlist.utf8)))
        #expect(!parse(Data(absentKeyPlist.utf8)))
        #expect(!parse(Data("not-a-plist".utf8)))

        let status = WakeOnLANEntitlementChecker.status(infoPlistFlag:provisioningProfileData:)
        #expect(status(false, Data(grantedPlist.utf8)) == .missing)
        #expect(status(true, Data(deniedPlist.utf8)) == .missing)
        #expect(status(true, Data(grantedPlist.utf8)) == .granted)
        #expect(status(true, nil) == .granted)
        #expect(WakeOnLANEntitlementChecker.status() == .missing)
    }

    @Test("Multicast build config matches VetroClient.entitlements and keeps SelfHosted disabled")
    func multicastEntitlementConfigMatchesBundleAndEntitlements() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let baseConfig = try String(
            contentsOf: repoRoot.appendingPathComponent("Config/Base.xcconfig"),
            encoding: .utf8
        )
        let selfHostedConfig = try String(
            contentsOf: repoRoot.appendingPathComponent("Config/SelfHosted.xcconfig"),
            encoding: .utf8
        )
        #expect(selfHostedConfig.contains("VETRO_MULTICAST_ENTITLEMENT_ENABLED = NO"))

        let entitlementsURL = repoRoot.appendingPathComponent("apps/ClientApple/VetroClient.entitlements")
        let entitlements = try #require(
            PropertyListSerialization.propertyList(
                from: Data(contentsOf: entitlementsURL),
                format: nil
            ) as? [String: Any]
        )
        let rawEntitlement = entitlements[WakeOnLANEntitlementChecker.multicastEntitlementKey] as? NSNumber
        let hasMulticast = rawEntitlement.map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
        let expectedLine = hasMulticast
            ? "VETRO_MULTICAST_ENTITLEMENT_ENABLED = YES"
            : "VETRO_MULTICAST_ENTITLEMENT_ENABLED = NO"
        #expect(baseConfig.contains(expectedLine))
        let configuredInBundle = WakeOnLANEntitlementChecker.parseInfoPlistFlag(
            Bundle.main.object(forInfoDictionaryKey: WakeOnLANEntitlementChecker.infoPlistConfiguredKey)
        )
        #expect(configuredInBundle == hasMulticast)
    }
}

extension ClientWakeOnLANTests {
    func pairWithMAC(
        hostKey: NoisePublicKey,
        mac: String,
        hostStore: PairedHostStore,
        identityStore: ClientIdentityStore
    ) async throws -> PairedHostRecord {
        let payload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2_000_000_000,
            endpoints: ["lan://192.168.1.20:51234"],
            hostName: "Studio Mac",
            wakeMACAddresses: [mac.uppercased()]
        )
        return try await QRScannerAdapter().pairHost(
            request: .qr(payload),
            context: PairingExecutionContext(
                hostStore: hostStore,
                identityStore: identityStore,
                clientName: "iPhone",
                nowUnixSeconds: 1_900_000_000,
                hostAllowance: { _ in .personal },
                hostAddressResolver: { _ in ["192.168.1.20"] },
                transportFactory: { _ in ScriptedHostUpdateTransport() }
            )
        )
    }

    func makeStore(
        keychain: InMemoryClientKeychainBackend,
        snapshotStore: WidgetSnapshotStore,
        clock: @escaping @Sendable () -> Int64 = { 2000 },
        transportFactory: @escaping QRScannerAdapter.TransportFactory = { _ in ScriptedHostUpdateTransport() }
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: PowerAlwaysAvailableBiometricPort(),
                preferences: InMemoryClientPreferenceBackend(),
                initialSceneState: .active
            ),
            enableBonjour: false,
            clock: clock,
            transportFactory: transportFactory,
            hostAddressResolver: { _ in ["192.168.1.20"] },
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: {},
            initialSceneActive: true
        )
    }

    func seedAsleepSnapshot(
        hostID: UUID,
        snapshotStore: WidgetSnapshotStore,
        now: Int64 = 1000
    ) throws {
        try snapshotStore.syncWidgetSnapshots(
            hosts: [
                WidgetHostSnapshot(
                    id: hostID,
                    displayName: "Studio Mac",
                    groupID: nil,
                    groupName: nil,
                    powerState: .asleep,
                    lastConnectedAtUnixSeconds: nil,
                    updatedAtUnixSeconds: now,
                    powerStateUpdatedAtUnixSeconds: now
                )
            ],
            groups: [],
            nowUnixSeconds: now
        )
    }

    func waitUntil(
        timeoutMs: Int = 2000,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
        while !condition() {
            if ContinuousClock.now >= deadline {
                throw NetworkAdapterError.requestTimedOut
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

final class WakeCounterBox: Sendable {
    private let count = Mutex(0)

    var value: Int {
        count.withLock { $0 }
    }

    func increment() {
        count.withLock { $0 += 1 }
    }
}

final class WakePacketBox: Sendable {
    private let storage = Mutex<[Data]>([])

    var packets: [Data] {
        storage.withLock { $0 }
    }

    func append(_ packet: Data) {
        storage.withLock { $0.append(packet) }
    }
}

final class WakeEffectLog: Sendable {
    private let log = Mutex<[String]>([])

    var entries: [String] {
        log.withLock { $0 }
    }

    func append(_ entry: String) {
        log.withLock { $0.append(entry) }
    }
}

actor WakeAsyncGate {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        signaled = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    func wait() async {
        guard !signaled else {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
