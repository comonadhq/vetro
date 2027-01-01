import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@MainActor
func waitForMac(_ condition: () async -> Bool) async throws {
    try await waitUntilMain(timeout: .seconds(20), condition: condition)
}

final class EndPowerPort: HostPowerControlPort {
    enum Call: Equatable, Sendable {
        case lock
        case sleep
    }

    struct State {
        var calls: [Call] = []
        var isLocked = false
        var isLockable = true
        var quiet = Duration.seconds(60)
        var asleep = Duration.zero
    }

    private let state = Mutex(State())

    var asleep: Duration {
        state.withLock(\.asleep)
    }

    var calls: [Call] {
        state.withLock(\.calls)
    }

    func change(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    func lockScreen() -> Bool {
        state.withLock { state in
            state.calls.append(.lock)
            state.isLocked = state.isLockable
            return true
        }
    }

    func isScreenLocked() -> Bool {
        state.withLock(\.isLocked)
    }

    func canSleepSystem() -> Bool {
        true
    }

    func sleepSystem() -> Bool {
        state.withLock { $0.calls.append(.sleep) }
        return true
    }

    func timeSinceLocalInput() -> Duration {
        state.withLock(\.quiet)
    }

    func unlockSessionState() -> HostUnlockSessionState {
        HostUnlockSessionState(
            isScreenLocked: isScreenLocked(),
            isOnConsole: true,
            isLoginDone: true,
            isSecureEventInputEnabled: false
        )
    }
}

@MainActor
struct EndingMac {
    let controller: HostSessionController
    let clock: HostManualClock
    let port: EndPowerPort
    let sleep: ScriptedSystemSleep
    let audit: InMemoryCareAuditLog
    let assertions: RecordingPowerAssertionPort
    let phoneKey: NoisePrivateKey
    let peer: PairedPeer

    var entries: [CareAuditEntry] {
        audit.snapshot().filter { $0.action.hasPrefix("session_end") }
    }

    static func start(
        _ action: SessionEndAction,
        hasSecondDevice: Bool = true,
        requestAudit: InMemoryCareAuditLog? = nil
    ) async throws -> Self {
        let clock = HostManualClock()
        let port = EndPowerPort()
        let sleep = ScriptedSystemSleep()
        let audit = InMemoryCareAuditLog()
        let assertions = RecordingPowerAssertionPort()
        let phoneKey = NoisePrivateKey()
        let peer = PairedPeer(
            id: "owner",
            name: "Owner iPhone",
            publicKey: phoneKey.publicKey,
            pairedAtUnixSeconds: 1000
        )
        let secondDevice = PairedPeer(
            id: "tablet",
            name: "Owner iPad",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 1000
        )
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: hasSecondDevice ? [peer, secondDevice] : [peer]),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            sharingSettings: .inMemory(wish: .on),
            powerServices: HostPowerServices(
                assertionPort: assertions,
                powerControlPort: port,
                lockPollInterval: .milliseconds(500),
                lockPollAttempts: 2,
                timeAsleep: { port.asleep },
                powerClock: clock,
                sleepObserver: sleep
            ),
            careServices: HostCareServices(auditLog: audit, requestAuditLog: requestAudit)
        )
        controller.setSessionEndAction(action)
        try await controller.startHosting(port: 0)
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        return Self(
            controller: controller,
            clock: clock,
            port: port,
            sleep: sleep,
            audit: audit,
            assertions: assertions,
            phoneKey: phoneKey,
            peer: peer
        )
    }

    func connect(saysHello: Bool = true) async throws -> ClientQuicTransport {
        let phone = ClientQuicTransport(clientStaticKey: phoneKey)
        _ = try await phone.connect(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: #require(controller.hostPublicKey)
        )
        if saysHello {
            _ = try await sendHelloAndAwaitWelcome(on: phone, deviceName: "Owner iPhone", supportsHEVC: true)
            try await waitForMac { controller.activeSessionWelcomeSent }
        } else {
            try await waitForMac { controller.activeSessionID != nil }
        }
        return phone
    }

    func waitForTimer() async throws {
        try await waitForMac { clock.pendingDeadlines.count == 1 && controller.activeSessionID == nil }
    }

    func stop() async {
        await controller.shutdownForTermination()
    }
}
