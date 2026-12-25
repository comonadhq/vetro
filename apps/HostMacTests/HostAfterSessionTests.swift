import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("When a Session Ends", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostAfterSessionTests {
    enum End: CaseIterable, Sendable {
        case phoneLeaves
        case ownerRevokes
    }

    @Test("The Mac locks 60 seconds after the Session ends [control:session-end-lock]", arguments: End.allCases)
    func locksAfterTheSession(end: End) async throws {
        let mac = try await EndingMac.start(.lock)
        let phone = try await mac.connect()
        switch end {
        case .phoneLeaves: await phone.close()
        case .ownerRevokes: try await mac.controller.revokePeer(mac.peer)
        }
        try await mac.waitForTimer()
        #expect(mac.clock.pendingDeadlines == [.seconds(60)] && mac.port.calls.isEmpty)
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.count == 1 }
        #expect(mac.port.calls == [.lock])
        let entry = try #require(mac.entries.first)
        #expect(entry.action == "session_end_lock" && entry.result == "done")
        #expect(entry.deviceName == "Owner iPhone")
        #expect(entry.peerKeyFingerprint == CareAuditFormatter.peerKeyFingerprint(for: mac.phoneKey.publicKey))
        #expect(entry.paths.isEmpty && entry.sessionID != nil)
        await mac.stop()
    }

    @Test("Sleep locks the Mac first, and a failed lock stops it [control:session-end-sleep]", arguments: [true, false])
    func locksBeforeSleep(isLockable: Bool) async throws {
        let mac = try await EndingMac.start(.sleep)
        mac.port.change { $0.isLockable = isLockable }
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        for _ in 0 ..< (isLockable ? 0 : 2) {
            try await waitForMac { mac.port.calls == [.lock] && !mac.clock.pendingDeadlines.isEmpty }
            mac.clock.advance(by: .milliseconds(500))
        }
        try await waitForMac { mac.entries.count == 1 }
        #expect(mac.port.calls == (isLockable ? [.lock, .sleep] : [.lock]))
        #expect(mac.entries.map(\.action) == ["session_end_sleep"])
        #expect(mac.entries.map(\.result) == [isLockable ? "done" : "lock_failed"])
        await mac.stop()
    }

    @Test("A Session that comes back stops the timer, and its own end starts a new one [control:session-end-return]")
    func newSessionStopsTheTimer() async throws {
        let mac = try await EndingMac.start(.lock)
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(40))
        let phone = try await mac.connect()
        #expect(mac.clock.pendingDeadlines.isEmpty)
        mac.clock.advance(by: .seconds(120))
        #expect(mac.port.calls.isEmpty && mac.entries.isEmpty)
        await phone.close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.port.calls == [.lock] }
        await mac.stop()
    }

    @Test("A phone that connects but starts no Session does not leave the Mac open [control:session-end-half-open]")
    func halfOpenConnectionKeepsTheWish() async throws {
        let mac = try await EndingMac.start(.lock)
        try await mac.connect().close()
        try await mac.waitForTimer()
        let silent = try await mac.connect(saysHello: false)
        try await waitForMac { mac.clock.pendingDeadlines.isEmpty }
        await silent.close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.port.calls == [.lock] }
        await mac.stop()
    }

    @Test("A person at the Mac in the last 30 seconds stops it [control:session-end-in-use]", arguments: [29, 30])
    func personAtTheMac(quietSeconds: Int) async throws {
        let mac = try await EndingMac.start(.lock)
        mac.port.change { $0.quiet = .seconds(quietSeconds) }
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.count == 1 }
        #expect(mac.port.calls == (quietSeconds < 30 ? [] : [.lock]))
        #expect(mac.entries.map(\.result) == [quietSeconds < 30 ? "skipped_mac_in_use" : "done"])
        await mac.stop()
    }

    @Test("A silent connection in place of an open Session does not leave the Mac open [control:session-end-replaced]")
    func replacedSessionKeepsTheWish() async throws {
        let mac = try await EndingMac.start(.lock)
        let phone = try await mac.connect()
        let first = try #require(mac.controller.activeSessionID)
        let silent = AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "owner",
            peerPublicKey: mac.phoneKey.publicKey,
            shortAuthenticationString: "123-456",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: .localNetwork
        )
        await mac.controller.handleSessionEvent(.connected(silent))
        #expect(mac.controller.activeSessionID == silent.sessionID)
        for session in [first, silent.sessionID] {
            await mac.controller.handleSessionEvent(
                .disconnected(sessionID: session, peerPublicKey: mac.phoneKey.publicKey, wasPreempted: true)
            )
        }
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.count == 1 }
        #expect(mac.port.calls == [.lock])
        #expect(mac.entries.map(\.sessionID) == [first.uuidString])
        await phone.close()
        await mac.stop()
    }

    @Test("A silent connection during the lock stops the sleep and keeps the wish [control:session-end-lock-stopped]")
    func silentConnectionDuringTheLock() async throws {
        let mac = try await EndingMac.start(.sleep)
        mac.port.change { $0.isLockable = false }
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.port.calls == [.lock] && !mac.clock.pendingDeadlines.isEmpty }
        let silent = try await mac.connect(saysHello: false)
        try await waitForMac { mac.entries.map(\.result) == ["stopped"] }
        mac.port.change { $0.isLockable = true }
        await silent.close()
        try await mac.waitForTimer()
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.map(\.result) == ["stopped", "done"] }
        #expect(mac.port.calls == [.lock, .lock, .sleep])
        await mac.stop()
    }

    @Test("A sleep from the phone keeps the wait for the time after the wake [control:session-end-phone-sleep]")
    func sleepFromThePhoneKeepsTheWait() async throws {
        let mac = try await EndingMac.start(.sleep)
        let phone = try await mac.connect()
        try await phone.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.sleepMac(requestID: UUID()).encode()
        ))
        try await waitForMac { mac.port.calls == [.lock, .sleep] }
        try await mac.waitForTimer()
        mac.port.change { $0.asleep = .seconds(3600) }
        for later in [60, 120] {
            try await waitForMac { mac.clock.pendingDeadlines == [.seconds(later)] }
            #expect(mac.port.calls == [.lock, .sleep] && mac.entries.isEmpty)
            mac.clock.advance(by: .seconds(60))
        }
        try await waitForMac { mac.entries.map(\.result) == ["done"] }
        #expect(mac.port.calls == [.lock, .sleep, .sleep])
        await mac.stop()
    }

    @Test("The Mac stays awake until the lock, and then the hold ends [control:session-end-hold]")
    func macStaysAwakeForTheWait() async throws {
        let mac = try await EndingMac.start(.lock)
        let phone = try await mac.connect()
        await phone.close()
        try await mac.waitForTimer()
        #expect(Array(mac.assertions.activeAssertions().values) == [.systemIdleSleep])
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.count == 1 }
        #expect(mac.assertions.activeAssertions().isEmpty)
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.controller.setSessionEndAction(.nothing)
        #expect(mac.assertions.activeAssertions().isEmpty)
        await mac.stop()
    }

    @Test("A revoke of the last device stops the sharing, so no wait starts [control:session-end-last-device]")
    func revokeOfTheLastDevice() async throws {
        let mac = try await EndingMac.start(.lock, hasSecondDevice: false)
        _ = try await mac.connect()
        try await mac.controller.revokePeer(mac.peer)
        #expect(!mac.controller.isHosting)
        #expect(mac.controller.power.sessionEndTask == nil)
        #expect(mac.port.calls.isEmpty && mac.entries.isEmpty)
        #expect(mac.assertions.activeAssertions().isEmpty)
        await mac.stop()
    }

    @Test("After a sleep in the wait, the Mac locks but gives a phone 60 seconds more [control:session-end-woken]")
    func sleepInTheWaitDelaysTheSleep() async throws {
        let mac = try await EndingMac.start(.sleep)
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.port.change { $0.asleep = .seconds(3600) }
        mac.clock.advance(by: .seconds(60))
        try await waitForMac { mac.entries.map(\.result) == ["locked_sleep_later"] }
        #expect(mac.port.calls == [.lock])
        for later in [120, 180] {
            try await waitForMac { mac.clock.pendingDeadlines == [.seconds(later)] }
            mac.port.change { $0.asleep += .seconds(later == 120 ? 600 : 0) }
            mac.clock.advance(by: .seconds(60))
        }
        try await waitForMac { mac.entries.map(\.result) == ["locked_sleep_later", "done"] }
        #expect(mac.port.calls == [.lock, .sleep])
        await mac.stop()
    }

    @Test("The wait counts only the time when the Mac is awake [control:session-end-awake]")
    func waitStopsWhileTheMacSleeps() {
        #expect(HostPowerServices().powerClock is SuspendingClock)
        #expect(SystemSleep.total >= .zero)
    }

    @Test("Do Nothing and Stop Sharing start no timer [control:session-end-nothing]", arguments: [
        SessionEndAction.nothing, .lock
    ])
    func noTimer(action: SessionEndAction) async throws {
        let mac = try await EndingMac.start(action)
        let phone = try await mac.connect()
        if action == .nothing {
            await phone.close()
            try await waitForMac { mac.controller.activeSessionID == nil }
        } else {
            await mac.controller.turnSharingOff()
        }
        #expect(mac.clock.pendingDeadlines.isEmpty)
        #expect(mac.controller.power.sessionEndTask == nil)
        #expect(mac.entries.isEmpty)
        #expect(!mac.port.calls.contains(.lock))
        await mac.stop()
    }

    @Test("Do Nothing during the wait stops the timer")
    func changedMind() async throws {
        let mac = try await EndingMac.start(.sleep)
        try await mac.connect().close()
        try await mac.waitForTimer()
        mac.controller.setSessionEndAction(.nothing)
        try await waitForMac { mac.clock.pendingDeadlines.isEmpty }
        #expect(mac.port.calls.isEmpty)
        await mac.stop()
    }

    @Test("The rule looks at the user, the lock and the last touch", arguments: [
        RuleCase(.lock, isOnConsole: false, result: .otherUser),
        RuleCase(.sleep, isOnConsole: false, isLocked: true, result: .otherUser),
        RuleCase(.lock, isLocked: true, quiet: 0, result: .alreadyLocked),
        RuleCase(.sleep, isLocked: true, result: nil),
        RuleCase(.sleep, isLocked: true, quiet: 5, result: .macInUse),
        RuleCase(.lock, quiet: 29, result: .macInUse),
        RuleCase(.lock, quiet: 30, result: nil)
    ])
    func rule(row: RuleCase) {
        #expect(SessionEndRule.reasonToSkip(row.action, state: row.state, quietFor: row.quiet) == row.result)
    }

    @Test("The choice stays after a restart, and an unknown value does nothing [control:session-end-setting]")
    func choiceIsSaved() throws {
        let name = "vetro-session-end-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(HostSharingSettings(defaults: defaults).sessionEndAction == .nothing)
        for action in SessionEndAction.allCases {
            HostSharingSettings(defaults: defaults).setSessionEndAction(action)
            #expect(HostSharingState(settings: HostSharingSettings(defaults: defaults)).sessionEndAction == action)
        }
        defaults.set("wake", forKey: HostSharingSettings.sessionEndActionKey)
        #expect(HostSharingSettings(defaults: defaults).sessionEndAction == .nothing)
    }
}

@MainActor
private func waitForMac(_ condition: () async -> Bool) async throws {
    try await waitUntilMain(timeout: .seconds(20), condition: condition)
}

struct RuleCase: Sendable {
    let action: SessionEndAction
    let state: HostUnlockSessionState
    let quiet: Duration
    let result: SessionEndResult?

    init(
        _ action: SessionEndAction,
        isOnConsole: Bool = true,
        isLocked: Bool = false,
        quiet: Int = 60,
        result: SessionEndResult?
    ) {
        self.action = action
        state = HostUnlockSessionState(
            isScreenLocked: isLocked,
            isOnConsole: isOnConsole,
            isLoginDone: true,
            isSecureEventInputEnabled: false
        )
        self.quiet = .seconds(quiet)
        self.result = result
    }
}

private final class EndPowerPort: HostPowerControlPort {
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
private struct EndingMac {
    let controller: HostSessionController
    let clock: HostManualClock
    let port: EndPowerPort
    let audit: InMemoryCareAuditLog
    let assertions: RecordingPowerAssertionPort
    let phoneKey: NoisePrivateKey
    let peer: PairedPeer

    var entries: [CareAuditEntry] {
        audit.snapshot().filter { $0.action.hasPrefix("session_end") }
    }

    static func start(_ action: SessionEndAction, hasSecondDevice: Bool = true) async throws -> Self {
        let clock = HostManualClock()
        let port = EndPowerPort()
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
                powerClock: clock
            ),
            careServices: HostCareServices(auditLog: audit)
        )
        controller.setSessionEndAction(action)
        try await controller.startHosting(port: 0)
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        return Self(
            controller: controller,
            clock: clock,
            port: port,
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
