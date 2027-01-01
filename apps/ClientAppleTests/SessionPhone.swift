import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

final class TestClock: Sendable {
    private let seconds = Mutex<Int64>(1_800_000_000)

    var now: Int64 {
        seconds.withLock { $0 }
    }

    func advance(by count: Int64) {
        seconds.withLock { $0 += count }
    }
}

final class TransportShelf: Sendable {
    private let made = Mutex<[ScriptedDisplayFocusTransport]>([])
    private let isNextHeld = Mutex(false)
    private let nextFrames = Mutex<[WireFrame]?>(nil)

    var last: ScriptedDisplayFocusTransport? {
        made.withLock { $0.last }
    }

    var count: Int {
        made.withLock { $0.count }
    }

    func holdNext() {
        isNextHeld.withLock { $0 = true }
    }

    func answerNext(with frames: [WireFrame]) {
        nextFrames.withLock { $0 = frames }
    }

    func next(with frames: [WireFrame]) -> ScriptedDisplayFocusTransport {
        let own = nextFrames.withLock { frames in
            defer { frames = nil }
            return frames
        }
        let isHeld = isNextHeld.withLock { held in
            defer { held = false }
            return held
        }
        let transport = ScriptedDisplayFocusTransport(initialInbound: own ?? frames, waitsAtGate: isHeld)
        made.withLock { $0.append(transport) }
        return transport
    }
}

struct SessionPhoneDoubles {
    var videoRenderer: HardwareVideoRenderer?
    var billing: any StoreKitBillingClient = CountingStoreKitClient()
    var network: (any NetworkPathMonitoring)?
    var clientTailnet: ClientTailnet?
    var dictation: (any OnDeviceDictationBackend)?
    var voiceClock: any Clock<Duration> = ContinuousClock()
    var faceID: any BiometricAuthPort = FixedBiometryFixturePort(biometry: .faceID)
}

@MainActor
struct SessionPhone {
    let store: WorkspaceStore
    let clock: TestClock
    let shelf: TransportShelf
    let defaults: UserDefaults
    let studio: PairedHostRecord
    let laptop: PairedHostRecord
    private let keychain: InMemoryClientKeychainBackend

    static func start(
        isLocked: Bool = false,
        hasPlan: Bool = true,
        reconnects: Bool = false,
        doubles: SessionPhoneDoubles = SessionPhoneDoubles()
    ) async throws -> Self {
        let keychain = InMemoryClientKeychainBackend()
        let studio = mac("Studio Mac", key: NoisePrivateKey().publicKey.hexString)
        let laptop = mac("MacBook Pro", key: NoisePrivateKey().publicKey.hexString)
        for mac in [studio, laptop] {
            try await PairedHostStore(backend: keychain).saveHost(mac)
        }
        let defaults = try #require(UserDefaults(suiteName: "vetro.phone.\(UUID().uuidString)"))
        return try await launch(
            macs: (studio, laptop),
            keychain: keychain,
            defaults: defaults,
            isLocked: isLocked,
            hasPlan: hasPlan,
            reconnects: reconnects,
            doubles: doubles
        )
    }

    func launchedAgain(isLocked: Bool = false) async throws -> Self {
        try await Self.launch(macs: (studio, laptop), keychain: keychain, defaults: defaults, isLocked: isLocked)
    }

    func save(_ mac: PairedHostRecord) async throws {
        try await PairedHostStore(backend: keychain).saveHost(mac)
    }

    func stop() async {
        await store.disconnect(reason: "test complete")
    }

    func wait(_ label: String, _ condition: @escaping @MainActor () async -> Bool) async throws {
        try await waitForClientCondition(label: label, condition: condition)
    }

    func receive(_ message: ControlMessage) async throws {
        try await #require(shelf.last).enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    func sentMessages() async -> [ControlMessage] {
        await shelf.last?.sentControlMessages ?? []
    }

    static func mac(_ name: String, key: String, endpoint: String = "lan://127.0.0.1:9443") -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: key.count == 1 ? String(repeating: key, count: 64) : key,
            endpoints: [endpoint],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }

    private static func launch(
        macs: (studio: PairedHostRecord, laptop: PairedHostRecord),
        keychain: InMemoryClientKeychainBackend,
        defaults: UserDefaults,
        isLocked: Bool = false,
        hasPlan: Bool = true,
        reconnects: Bool = false,
        doubles: SessionPhoneDoubles = SessionPhoneDoubles()
    ) async throws -> Self {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
        let frames = try TestVideoEncoderHelper.makeWelcomeAndInitialSurfaceFrames(hostName: "Mac", display: display)
        let (shelf, clock) = (TransportShelf(), TestClock())
        let preferences = InMemoryClientPreferenceBackend()
        preferences.set(isLocked, forKey: FaceIDLockController.preferenceKey)
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: hasPlan ? .selfBuilt : .storeKitManaged,
                billingClient: doubles.billing
            ),
            videoRenderer: doubles.videoRenderer ?? HardwareVideoRenderer(sink: DisplayFocusTestSink()),
            faceIDLockController: FaceIDLockController(
                authPort: doubles.faceID,
                preferences: preferences
            ),
            enableBonjour: false,
            clock: { clock.now },
            transportFactory: { _ in shelf.next(with: frames) },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                guard reconnects else {
                    throw .requestTimedOut
                }
                return 5
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw .requestTimedOut },
            clientTailnet: doubles.clientTailnet,
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: doubles.network,
            productivityConfig: ClientProductivityConfiguration(
                toolbarDefaults: defaults,
                dictationBackend: doubles.dictation,
                displaySettleTime: .milliseconds(10),
                voiceClock: doubles.voiceClock
            )
        )
        store.firstScreen.windowsPause = .milliseconds(10)
        await store.loadPairedHosts()
        return Self(
            store: store,
            clock: clock,
            shelf: shelf,
            defaults: defaults,
            studio: macs.studio,
            laptop: macs.laptop,
            keychain: keychain
        )
    }
}
