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
    let assertionPort: (any PowerAssertionPort)?
    let powerControlPort: (any HostPowerControlPort)?
    let lockPollInterval: Duration
    let lockPollAttempts: Int
    let powerClock: any Clock<Duration>
    let resourceSampler: (any HostResourceSampling)?
    let resourceWatchInterval: Duration
    let resourceClock: any Clock<Duration>

    init(
        assertionPort: (any PowerAssertionPort)? = nil,
        powerControlPort: (any HostPowerControlPort)? = nil,
        lockPollInterval: Duration = .milliseconds(50),
        lockPollAttempts: Int = 20,
        powerClock: any Clock<Duration> = ContinuousClock(),
        resourceSampler: (any HostResourceSampling)? = nil,
        resourceWatchInterval: Duration = .seconds(2),
        resourceClock: any Clock<Duration> = ContinuousClock()
    ) {
        self.assertionPort = assertionPort
        self.powerControlPort = powerControlPort
        self.lockPollInterval = lockPollInterval
        self.lockPollAttempts = lockPollAttempts
        self.powerClock = powerClock
        self.resourceSampler = resourceSampler
        self.resourceWatchInterval = resourceWatchInterval
        self.resourceClock = resourceClock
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

        var isEmpty: Bool {
            systemAssertionID == nil && displayAssertionID == nil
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
        let staleIDsToRelease = holds.withLock { state -> [UInt32] in
            var released: [UInt32] = []
            for (existingSessionID, handles) in state where existingSessionID != sessionID {
                if let displayID = handles.displayAssertionID {
                    released.append(displayID)
                }
                if let systemID = handles.systemAssertionID {
                    released.append(systemID)
                }
            }
            let current = state[sessionID] ?? SessionAssertionHandles()
            state = [sessionID: current]
            return released
        }
        for id in staleIDsToRelease {
            port.releaseAssertion(id: id)
        }

        let missingKinds = holds.withLock { state -> (needSystem: Bool, needDisplay: Bool) in
            let current = state[sessionID] ?? SessionAssertionHandles()
            return (
                includeSystem && current.systemAssertionID == nil,
                includeDisplay && current.displayAssertionID == nil
            )
        }

        let createdSystemID = missingKinds.needSystem
            ? port.createAssertion(kind: .systemIdleSleep, name: assertionName)
            : nil
        let createdDisplayID = missingKinds.needDisplay
            ? port.createAssertion(kind: .displayIdleSleep, name: assertionName)
            : nil

        let redundantIDs = holds.withLock { state -> [UInt32] in
            guard var current = state[sessionID] else {
                return [createdDisplayID, createdSystemID].compactMap(\.self)
            }
            var extra: [UInt32] = []
            if let createdSystemID {
                if current.systemAssertionID == nil {
                    current.systemAssertionID = createdSystemID
                } else {
                    extra.append(createdSystemID)
                }
            }
            if let createdDisplayID {
                if current.displayAssertionID == nil {
                    current.displayAssertionID = createdDisplayID
                } else {
                    extra.append(createdDisplayID)
                }
            }
            if current.isEmpty {
                state.removeValue(forKey: sessionID)
            } else {
                state[sessionID] = current
            }
            return extra
        }
        for id in redundantIDs {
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
            if current.isEmpty {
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
            guard let removed = state.removeValue(forKey: sessionID) else {
                return []
            }
            return [removed.displayAssertionID, removed.systemAssertionID].compactMap(\.self)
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
        for id in released.values.flatMap({ [$0.displayAssertionID, $0.systemAssertionID].compactMap(\.self) }) {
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
            guard let handles = state[sessionID] else {
                return false
            }
            return !handles.isEmpty
        }
    }

    var activeSessionCount: Int {
        holds.withLock(\.count)
    }

    var activeAssertionCount: Int {
        holds.withLock { state in
            state.values.reduce(0) { count, handles in
                count + (handles.systemAssertionID != nil ? 1 : 0) + (handles.displayAssertionID != nil ? 1 : 0)
            }
        }
    }
}
