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

    public struct VirtualDisplayHandleInfo: Equatable, Sendable {
        public let leaseID: UUID
        public let displayID: UInt32

        public init(leaseID: UUID, displayID: UInt32) {
            self.leaseID = leaseID
            self.displayID = displayID
        }
    }

    public protocol VirtualDisplayDriver: Sendable {
        func isAvailable() async -> Bool
        func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32
        ) async -> VirtualDisplayHandleInfo?
        func applyMode(leaseID: UUID, mode: RetinaDisplayMode) async -> Bool
        func releaseDisplay(leaseID: UUID) async
        func isDisplayOnline(_ displayID: UInt32) async -> Bool
    }

    public actor CoreGraphicsVirtualDisplayDriver: VirtualDisplayDriver {
        public static let vendorID: UInt32 = 0x5654
        public static let productID: UInt32 = 0x0001

        private let callbackQueue = DispatchQueue(label: "uk.co.comonad.vetro.virtual-display.spi")
        private var handles: [UUID: VTVirtualDisplayHandle] = [:]

        public init() {}

        public func isAvailable() async -> Bool {
            VTVirtualDisplaySPIAvailable()
        }

        public func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            var error: NSError?
            guard let handle = VTCreateVirtualDisplay(
                name,
                mode.pointWidth,
                mode.pointHeight,
                RetinaDisplayMode.maxPixelWidth,
                RetinaDisplayMode.maxPixelHeight,
                Self.vendorID,
                Self.productID,
                serial,
                callbackQueue,
                &error
            ) else {
                return nil
            }
            let leaseID = UUID()
            handles[leaseID] = handle
            return VirtualDisplayHandleInfo(leaseID: leaseID, displayID: handle.displayID)
        }

        public func applyMode(leaseID: UUID, mode: RetinaDisplayMode) async -> Bool {
            guard let handle = handles[leaseID] else {
                return false
            }
            var error: NSError?
            return VTApplyVirtualDisplayMode(handle, mode.pointWidth, mode.pointHeight, &error)
        }

        public func releaseDisplay(leaseID: UUID) async {
            guard let handle = handles.removeValue(forKey: leaseID) else {
                return
            }
            VTReleaseVirtualDisplayHandle(handle)
        }
    }

    public extension CoreGraphicsVirtualDisplayDriver {
        nonisolated func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            VTIsDisplayOnline(displayID)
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
        private var activeLease: ActiveLease?
        private var retiredOwners: Set<UUID> = []
        private var ownerReleaseGeneration: [UUID: UInt64] = [:]
        private var pendingRemovalDisplayIDs: Set<UInt32> = []
        private var inFlightCreations: [UUID: UUID] = [:]

        public init(
            driver: any VirtualDisplayDriver = CoreGraphicsVirtualDisplayDriver(),
            serialStore: any VirtualDisplaySerialStoring = FileVirtualDisplaySerialStore(),
            removalTimeout: Duration = .milliseconds(750),
            pollInterval: Duration = .milliseconds(25)
        ) {
            self.driver = driver
            self.serialStore = serialStore
            self.removalTimeout = removalTimeout
            self.pollInterval = pollInterval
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
            guard !retiredOwners.contains(ownerID) else {
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            let targetMode = RetinaDisplayMode.resolve(request)
            if let existing = activeLease {
                guard existing.ownerID == ownerID else {
                    return .physicalDisplayRequired(.ownerConflict)
                }
                return await applyExistingLease(existing, targetMode: targetMode, aspect: request.aspect)
            }
            return await createLease(ownerID: ownerID, targetMode: targetMode, aspect: request.aspect)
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
            aspect: DisplayAspect
        ) async -> VirtualDisplayResolution {
            let applied = await driver.applyMode(leaseID: existing.leaseID, mode: targetMode)
            guard !retiredOwners.contains(existing.ownerID),
                  var current = activeLease,
                  current.leaseID == existing.leaseID
            else {
                return .physicalDisplayRequired(.ownerInvalidated)
            }
            guard applied else {
                return .unchanged(id: current.displayID, mode: current.mode, rejection: .applyRejected)
            }
            current.mode = targetMode
            current.aspect = aspect
            activeLease = current
            return .virtualDisplay(id: current.displayID, mode: targetMode)
        }

        private func createLease(
            ownerID: UUID,
            targetMode: RetinaDisplayMode,
            aspect: DisplayAspect
        ) async -> VirtualDisplayResolution {
            let startGeneration = ownerReleaseGeneration[ownerID, default: 0]
            guard await driver.isAvailable() else {
                return .physicalDisplayRequired(.unavailable)
            }
            guard !retiredOwners.contains(ownerID),
                  ownerReleaseGeneration[ownerID, default: 0] == startGeneration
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

            guard let created = await driver.createDisplay(name: "Vetro Display", mode: targetMode, serial: serial)
            else {
                return .physicalDisplayRequired(.creationFailed)
            }
            guard !retiredOwners.contains(ownerID),
                  ownerReleaseGeneration[ownerID, default: 0] == startGeneration,
                  activeLease == nil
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
#endif
