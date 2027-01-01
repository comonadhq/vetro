import CoreProtocol
import Foundation
import IOKit.pwr_mgt
import Synchronization

enum HostPowerAssertionKind: Equatable, Hashable, Sendable {
    case systemIdleSleep
    case displayIdleSleep
}

protocol PowerAssertionPort: Sendable {
    func createAssertion(kind: HostPowerAssertionKind, name: String) -> UInt32?
    func releaseAssertion(id: UInt32)
}

struct IOKitPowerAssertionPort: PowerAssertionPort {
    func createAssertion(kind: HostPowerAssertionKind, name: String) -> UInt32? {
        let assertionType: CFString = switch kind {
        case .systemIdleSleep:
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString
        case .displayIdleSleep:
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString
        }
        var assertionID: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            assertionType,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name as CFString,
            &assertionID
        )
        guard status == kIOReturnSuccess else {
            return nil
        }
        return assertionID
    }

    func releaseAssertion(id: UInt32) {
        _ = IOPMAssertionRelease(IOPMAssertionID(id))
    }
}

final class NoOpPowerAssertionPort: PowerAssertionPort {
    private let nextID = Mutex<UInt32>(1)

    func createAssertion(kind _: HostPowerAssertionKind, name _: String) -> UInt32? {
        nextID.withLock { current in
            let assigned = current
            current &+= 1
            if current == 0 {
                current = 1
            }
            return assigned
        }
    }

    func releaseAssertion(id _: UInt32) {}
}

struct HostPowerServices {
    typealias StatusReading = @Sendable () async -> HostResourceSnapshot?

    let assertionPort: (any PowerAssertionPort)?
    let powerControlPort: (any HostPowerControlPort)?
    let lockPollInterval: Duration
    let lockPollAttempts: Int
    let sessionEndDelay: Duration
    let timeAsleep: @Sendable () -> Duration
    let powerClock: any Clock<Duration>
    let resourceSampler: (any HostResourceSampling)?
    let resourceWatchInterval: Duration
    let resourceClock: any Clock<Duration>
    let sleepObserver: (any HostSystemSleepObserving)?
    let sleepNoticeLife: Duration
    let statusReading: StatusReading?
    let powerSource: (any HostPowerSourceObserving)?

    init(
        assertionPort: (any PowerAssertionPort)? = nil,
        powerControlPort: (any HostPowerControlPort)? = nil,
        lockPollInterval: Duration = .milliseconds(50),
        lockPollAttempts: Int = 20,
        sessionEndDelay: Duration = .seconds(60),
        timeAsleep: @escaping @Sendable () -> Duration = { SystemSleep.total },
        powerClock: any Clock<Duration> = SuspendingClock(),
        resourceSampler: (any HostResourceSampling)? = nil,
        resourceWatchInterval: Duration = .seconds(2),
        resourceClock: any Clock<Duration> = ContinuousClock(),
        sleepObserver: (any HostSystemSleepObserving)? = nil,
        sleepNoticeLife: Duration = .seconds(30),
        statusReading: StatusReading? = nil,
        powerSource: (any HostPowerSourceObserving)? = nil
    ) {
        self.assertionPort = assertionPort
        self.powerControlPort = powerControlPort
        self.lockPollInterval = lockPollInterval
        self.lockPollAttempts = lockPollAttempts
        self.sessionEndDelay = sessionEndDelay
        self.timeAsleep = timeAsleep
        self.powerClock = powerClock
        self.resourceSampler = resourceSampler
        self.resourceWatchInterval = resourceWatchInterval
        self.resourceClock = resourceClock
        self.sleepObserver = sleepObserver
        self.sleepNoticeLife = sleepNoticeLife
        self.statusReading = statusReading
        self.powerSource = powerSource
    }
}

struct HostReleasedHold: Equatable, Sendable {
    let system: Bool
    let display: Bool
}

final class HostSessionHold: Sendable {
    private struct SessionAssertionHandles {
        var systemAssertionID: UInt32?
        var displayAssertionID: UInt32?

        var assertionIDs: [UInt32] {
            [displayAssertionID, systemAssertionID].compactMap(\.self)
        }
    }

    private let port: any PowerAssertionPort
    private let assertionName: String
    private let holds = Mutex<[UUID: SessionAssertionHandles]>([:])

    init(port: any PowerAssertionPort, assertionName: String = "Vetro active Session") {
        self.port = port
        self.assertionName = assertionName
    }

    deinit {
        releaseAllSessions()
    }

    func acquire(for sessionID: UUID, includeSystem: Bool = true, includeDisplay: Bool = true) {
        let staleIDs = holds.withLock { state -> [UInt32] in
            let stale = state.filter { $0.key != sessionID }.values.flatMap(\.assertionIDs)
            var handles = state[sessionID] ?? SessionAssertionHandles()
            if includeSystem, handles.systemAssertionID == nil {
                handles.systemAssertionID = port.createAssertion(kind: .systemIdleSleep, name: assertionName)
            }
            if includeDisplay, handles.displayAssertionID == nil {
                handles.displayAssertionID = port.createAssertion(kind: .displayIdleSleep, name: assertionName)
            }
            state = handles.assertionIDs.isEmpty ? [:] : [sessionID: handles]
            return stale
        }
        for id in staleIDs {
            port.releaseAssertion(id: id)
        }
    }

    func releaseDisplayHold(for sessionID: UUID) {
        let displayID = holds.withLock { state -> UInt32? in
            guard var current = state[sessionID] else {
                return nil
            }
            let removed = current.displayAssertionID
            current.displayAssertionID = nil
            if current.assertionIDs.isEmpty {
                state.removeValue(forKey: sessionID)
            } else {
                state[sessionID] = current
            }
            return removed
        }
        if let displayID {
            port.releaseAssertion(id: displayID)
        }
    }

    func releaseAll(for sessionID: UUID) {
        let idsToRelease = holds.withLock { state -> [UInt32] in
            state.removeValue(forKey: sessionID)?.assertionIDs ?? []
        }
        for id in idsToRelease {
            port.releaseAssertion(id: id)
        }
    }

    @discardableResult
    func releaseAllSessions() -> [UUID: HostReleasedHold] {
        let released = holds.withLock { state in
            defer { state.removeAll() }
            return state
        }
        for id in released.values.flatMap(\.assertionIDs) {
            port.releaseAssertion(id: id)
        }
        return released.mapValues { handles in
            HostReleasedHold(system: handles.systemAssertionID != nil, display: handles.displayAssertionID != nil)
        }
    }

    func hasSystemHold(for sessionID: UUID) -> Bool {
        holds.withLock { $0[sessionID]?.systemAssertionID != nil }
    }

    func hasDisplayHold(for sessionID: UUID) -> Bool {
        holds.withLock { $0[sessionID]?.displayAssertionID != nil }
    }

    func hasHold(for sessionID: UUID) -> Bool {
        holds.withLock { state in
            state[sessionID]?.assertionIDs.isEmpty == false
        }
    }

    var activeSessionCount: Int {
        holds.withLock(\.count)
    }

    var activeAssertionCount: Int {
        holds.withLock { state in
            state.values.flatMap(\.assertionIDs).count
        }
    }
}
