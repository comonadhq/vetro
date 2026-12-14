#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Dispatch
    import Foundation
    import Synchronization
    import VirtualDisplaySPI

    public enum TeardownDeadline {
        @discardableResult
        public static func wait<T: Sendable>(
            for task: Task<T, Never>,
            until deadline: ContinuousClock.Instant,
            cancelOnTimeout: Bool = false
        ) async -> T? {
            guard ContinuousClock.now < deadline else {
                if cancelOnTimeout {
                    task.cancel()
                }
                return nil
            }
            return await withCheckedContinuation { continuation in
                let resumed = Mutex(false)
                let resumeOnce: @Sendable (T?) -> Void = { value in
                    let shouldResume = resumed.withLock { already in
                        guard !already else { return false }
                        already = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(returning: value)
                    }
                }
                let timerTask = Task {
                    do {
                        try await Task.sleep(until: deadline)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    if cancelOnTimeout {
                        task.cancel()
                    }
                    resumeOnce(nil)
                }
                Task {
                    let result = await task.value
                    resumeOnce(result)
                    timerTask.cancel()
                }
            }
        }
    }

    public actor VetroDisplayManager: VirtualDisplayProviding {
        private struct ActiveLease {
            let leaseID: UUID
            let ownerID: UUID
            let displayID: UInt32
            var mode: RetinaDisplayMode
            var aspect: DisplayAspect
        }

        private let driver: any VirtualDisplayDriver
        private let serialStore: any VirtualDisplaySerialStoring
        private let removalTimeout: Duration
        private let pollInterval: Duration
        private let now: @Sendable () -> ContinuousClock.Instant
        private var activeLease: ActiveLease?
        private var retiredOwners: Set<UUID> = []
        private var ownerReleaseGeneration: [UUID: UInt64] = [:]
        private var pendingRemovalDisplayIDs: Set<UInt32> = []
        private var inFlightCreations: [UUID: UUID] = [:]

        public init(
            driver: any VirtualDisplayDriver = CoreGraphicsVirtualDisplayDriver(),
            serialStore: any VirtualDisplaySerialStoring = FileVirtualDisplaySerialStore(),
            removalTimeout: Duration = .milliseconds(750),
            pollInterval: Duration = .milliseconds(25),
            now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
        ) {
            self.driver = driver
            self.serialStore = serialStore
            self.removalTimeout = removalTimeout
            self.pollInterval = pollInterval
            self.now = now
        }

        public var hasActiveLease: Bool {
            activeLease != nil
        }

        public func activeVirtualDisplayID(for ownerID: UUID) async -> UInt32? {
            guard activeLease?.ownerID == ownerID else {
                return nil
            }
            return activeLease?.displayID
        }

        public func activeVirtualDisplayAspect(for ownerID: UUID) async -> DisplayAspect? {
            guard activeLease?.ownerID == ownerID else {
                return nil
            }
            return activeLease?.aspect
        }

        public func invalidateOwner(_ ownerID: UUID) async {
            retiredOwners.insert(ownerID)
            ownerReleaseGeneration[ownerID, default: 0] &+= 1
        }

        public func configure(ownerID: UUID, request: VirtualDisplayRequest) async -> VirtualDisplayResolution {
            await configure(ownerID: ownerID, request: request, isAuthorized: { true })
        }

        public func configure(
            ownerID: UUID,
            request: VirtualDisplayRequest,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayResolution {
            guard !retiredOwners.contains(ownerID), isAuthorized() else {
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            let targetMode = RetinaDisplayMode.resolve(request)
            if let existing = activeLease {
                guard existing.ownerID == ownerID else {
                    return .physicalDisplayRequired(.ownerConflict)
                }
                return await applyExistingLease(
                    existing,
                    targetMode: targetMode,
                    aspect: request.aspect,
                    isAuthorized: isAuthorized
                )
            }
            return await createLease(
                ownerID: ownerID,
                targetMode: targetMode,
                aspect: request.aspect,
                isAuthorized: isAuthorized
            )
        }

        public func release(ownerID: UUID) async -> DisplayReleaseReceipt {
            await release(ownerID: ownerID, deadline: nil)
        }

        public func release(ownerID: UUID, deadline: ContinuousClock.Instant?) async -> DisplayReleaseReceipt {
            let defaultDeadline = ContinuousClock.now + removalTimeout
            let effectiveDeadline = deadline.map { min($0, defaultDeadline) } ?? defaultDeadline
            ownerReleaseGeneration[ownerID, default: 0] &+= 1
            if let existing = activeLease, existing.ownerID == ownerID {
                activeLease = nil
                pendingRemovalDisplayIDs.insert(existing.displayID)
                let leaseID = existing.leaseID
                let releaseTask = Task { [driver] in
                    await driver.releaseDisplay(leaseID: leaseID)
                }
                if await TeardownDeadline.wait(for: releaseTask, until: effectiveDeadline) == nil {
                    return .pendingRemoval(pendingRemovalDisplayIDs)
                }
            }
            return await awaitRemoval(waitForInFlightOwner: ownerID, effectiveDeadline: effectiveDeadline)
        }

        public func releaseAll() async -> DisplayReleaseReceipt {
            await releaseAll(deadline: nil)
        }

        public func releaseAll(deadline: ContinuousClock.Instant?) async -> DisplayReleaseReceipt {
            let defaultDeadline = ContinuousClock.now + removalTimeout
            let effectiveDeadline = deadline.map { min($0, defaultDeadline) } ?? defaultDeadline
            var leaseToRelease: UUID?
            if let existing = activeLease {
                retiredOwners.insert(existing.ownerID)
                ownerReleaseGeneration[existing.ownerID, default: 0] &+= 1
                activeLease = nil
                pendingRemovalDisplayIDs.insert(existing.displayID)
                leaseToRelease = existing.leaseID
            }
            for owner in inFlightCreations.values {
                retiredOwners.insert(owner)
                ownerReleaseGeneration[owner, default: 0] &+= 1
            }
            if let leaseToRelease {
                let releaseTask = Task { [driver] in
                    await driver.releaseDisplay(leaseID: leaseToRelease)
                }
                if await TeardownDeadline.wait(for: releaseTask, until: effectiveDeadline) == nil {
                    return .pendingRemoval(pendingRemovalDisplayIDs)
                }
            }
            return await awaitRemoval(waitForInFlightOwner: nil, effectiveDeadline: effectiveDeadline)
        }

        private func applyExistingLease(
            _ existing: ActiveLease,
            targetMode: RetinaDisplayMode,
            aspect: DisplayAspect,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayResolution {
            guard isAuthorized() else {
                return .unchanged(id: existing.displayID, mode: existing.mode, rejection: .ownerInvalidated)
            }
            let applied = await driver.applyMode(
                leaseID: existing.leaseID,
                mode: targetMode,
                isAuthorized: isAuthorized
            )
            guard !retiredOwners.contains(existing.ownerID),
                  var current = activeLease,
                  current.leaseID == existing.leaseID
            else {
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            guard applied else {
                let rejection: VirtualDisplayFallback = isAuthorized() ? .applyRejected : .ownerInvalidated
                return .unchanged(id: current.displayID, mode: current.mode, rejection: rejection)
            }
            guard isAuthorized() else {
                _ = await driver.applyMode(leaseID: current.leaseID, mode: existing.mode)
                return .unchanged(id: current.displayID, mode: existing.mode, rejection: .ownerInvalidated)
            }
            current.mode = targetMode
            current.aspect = aspect
            activeLease = current
            return .virtualDisplay(id: current.displayID, mode: targetMode)
        }

        private func createLease(
            ownerID: UUID,
            targetMode: RetinaDisplayMode,
            aspect: DisplayAspect,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayResolution {
            let startGeneration = ownerReleaseGeneration[ownerID, default: 0]
            guard isAuthorized() else {
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            guard await driver.isAvailable() else {
                return .physicalDisplayRequired(.unavailable)
            }
            guard !retiredOwners.contains(ownerID),
                  ownerReleaseGeneration[ownerID, default: 0] == startGeneration,
                  isAuthorized()
            else {
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            guard activeLease == nil else {
                return .physicalDisplayRequired(.ownerConflict)
            }
            let serial: UInt32
            do {
                serial = try serialStore.reserveNextSerial()
            } catch {
                return .physicalDisplayRequired(.serialUnavailable)
            }
            let creationID = UUID()
            inFlightCreations[creationID] = ownerID
            defer { inFlightCreations.removeValue(forKey: creationID) }

            guard let created = await driver.createDisplay(
                name: "Vetro Display",
                mode: targetMode,
                serial: serial,
                isAuthorized: isAuthorized
            ) else {
                return .physicalDisplayRequired(isAuthorized() ? .creationFailed : .ownerInvalidated)
            }
            guard !retiredOwners.contains(ownerID),
                  ownerReleaseGeneration[ownerID, default: 0] == startGeneration,
                  activeLease == nil,
                  isAuthorized()
            else {
                pendingRemovalDisplayIDs.insert(created.displayID)
                await driver.releaseDisplay(leaseID: created.leaseID)
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            activeLease = ActiveLease(
                leaseID: created.leaseID,
                ownerID: ownerID,
                displayID: created.displayID,
                mode: targetMode,
                aspect: aspect
            )
            return .virtualDisplay(id: created.displayID, mode: targetMode)
        }

        private func awaitRemoval(
            waitForInFlightOwner: UUID?,
            effectiveDeadline: ContinuousClock.Instant
        ) async -> DisplayReleaseReceipt {
            while true {
                let snapshot = pendingRemovalDisplayIDs
                for displayID in snapshot {
                    let checkTask = Task { [driver] in
                        await driver.isDisplayOnline(displayID)
                    }
                    guard let online = await TeardownDeadline.wait(
                        for: checkTask,
                        until: effectiveDeadline,
                        cancelOnTimeout: true
                    ) else {
                        return .pendingRemoval(pendingRemovalDisplayIDs)
                    }
                    if !online {
                        pendingRemovalDisplayIDs.remove(displayID)
                    }
                }
                let hasInFlight = hasPendingCreation(for: waitForInFlightOwner)
                if pendingRemovalDisplayIDs.isEmpty, !hasInFlight {
                    return .removed
                }
                let remaining = ContinuousClock.now.duration(to: effectiveDeadline)
                if remaining <= .zero {
                    return .pendingRemoval(pendingRemovalDisplayIDs)
                }
                if pendingRemovalDisplayIDs.isSubset(of: snapshot) {
                    try? await Task.sleep(for: min(pollInterval, remaining))
                }
            }
        }

        private func hasPendingCreation(for ownerID: UUID?) -> Bool {
            if let ownerID {
                return inFlightCreations.values.contains(ownerID)
            }
            return !inFlightCreations.isEmpty
        }
    }

    final class AuthorizedReleaseGate: Sendable {
        private struct State {
            var authorized = false
            var expired = false
            var timedOut = false
        }

        private let deadline: ContinuousClock.Instant
        private let now: @Sendable () -> ContinuousClock.Instant
        private let state = Mutex(State())

        init(
            deadline: ContinuousClock.Instant,
            now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
        ) {
            self.deadline = deadline
            self.now = now
        }

        var wasRejectedByDeadline: Bool {
            state.withLock { $0.timedOut }
        }

        func evaluate(isAuthorized: @Sendable () -> Bool) -> Bool {
            let canProceed: Bool = state.withLock { current in
                guard !current.expired, now() < deadline else {
                    current.timedOut = true
                    return false
                }
                return true
            }
            guard canProceed else {
                return false
            }
            let allowed = isAuthorized()
            return state.withLock { current in
                guard !current.expired, now() < deadline else {
                    current.timedOut = true
                    return false
                }
                guard allowed else {
                    return false
                }
                current.authorized = true
                return true
            }
        }

        func evaluateOffActor(
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: self.evaluate(isAuthorized: isAuthorized))
                }
            }
        }

        func expireIfUnauthorized() -> Bool {
            state.withLock { current -> Bool in
                if !current.authorized {
                    current.expired = true
                }
                return current.authorized
            }
        }
    }

    extension VetroDisplayManager {
        public func releaseIfAuthorized(
            ownerID: UUID,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> AuthorizedDisplayReleaseResult {
            let effectiveDeadline = now() + removalTimeout
            if let rejection = await checkInitialReleaseAuthorization(
                deadline: effectiveDeadline,
                isAuthorized: isAuthorized
            ) {
                return rejection
            }
            if let existing = activeLease, existing.ownerID == ownerID {
                let leaseID = existing.leaseID
                let displayID = existing.displayID
                let gate = AuthorizedReleaseGate(deadline: effectiveDeadline, now: now)
                let driverAuth: @Sendable () -> Bool = {
                    gate.evaluate(isAuthorized: isAuthorized)
                }
                let releaseTask = Task { [weak self, driver] () -> Bool in
                    let released = await driver.releaseDisplay(leaseID: leaseID, isAuthorized: driverAuth)
                    if released {
                        await self?.completeAuthorizedRelease(
                            ownerID: ownerID,
                            leaseID: leaseID,
                            displayID: displayID
                        )
                    }
                    return released
                }
                guard let released = await TeardownDeadline.wait(for: releaseTask, until: effectiveDeadline) else {
                    if gate.expireIfUnauthorized() {
                        return .released(.pendingRemoval(pendingRemovalDisplayIDs.union([displayID])))
                    }
                    return .timedOutUnstarted
                }
                guard released else {
                    return (gate.wasRejectedByDeadline || now() >= effectiveDeadline)
                        ? .timedOutUnstarted
                        : .unauthorized
                }
                completeAuthorizedRelease(ownerID: ownerID, leaseID: leaseID, displayID: displayID)
            } else {
                ownerReleaseGeneration[ownerID, default: 0] &+= 1
            }
            return await .released(awaitRemoval(waitForInFlightOwner: ownerID, effectiveDeadline: effectiveDeadline))
        }

        private func checkInitialReleaseAuthorization(
            deadline: ContinuousClock.Instant,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> AuthorizedDisplayReleaseResult? {
            let gate = AuthorizedReleaseGate(deadline: deadline, now: now)
            let authTask = Task {
                await gate.evaluateOffActor(isAuthorized: isAuthorized)
            }
            guard let authorized = await TeardownDeadline.wait(for: authTask, until: deadline) else {
                _ = gate.expireIfUnauthorized()
                return .timedOutUnstarted
            }
            guard !gate.wasRejectedByDeadline, now() < deadline else {
                return .timedOutUnstarted
            }
            guard authorized else {
                return .unauthorized
            }
            return nil
        }

        private func completeAuthorizedRelease(ownerID: UUID, leaseID: UUID, displayID: UInt32) {
            guard activeLease?.leaseID == leaseID else {
                return
            }
            ownerReleaseGeneration[ownerID, default: 0] &+= 1
            activeLease = nil
            pendingRemovalDisplayIDs.insert(displayID)
        }
    }
#endif
