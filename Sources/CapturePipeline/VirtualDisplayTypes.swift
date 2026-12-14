import CoreProtocol
import Foundation

public enum VirtualDisplayFallback: UInt8, Equatable, Sendable {
    case unavailable = 1
    case buildExcluded = 2
    case creationFailed = 3
    case applyRejected = 4
    case serialUnavailable = 5
    case ownerConflict = 6
    case ownerInvalidated = 7
}

public enum VirtualDisplayResolution: Equatable, Sendable {
    case virtualDisplay(id: UInt32, mode: RetinaDisplayMode)
    case physicalDisplayRequired(VirtualDisplayFallback)
    case unchanged(id: UInt32, mode: RetinaDisplayMode, rejection: VirtualDisplayFallback)
}

public enum DisplayReleaseReceipt: Equatable, Sendable {
    case removed
    case pendingRemoval(Set<UInt32>)
}

public enum AuthorizedDisplayReleaseResult: Equatable, Sendable {
    case released(DisplayReleaseReceipt)
    case unauthorized
    case timedOutUnstarted
}

public protocol VirtualDisplayProviding: Sendable {
    func configure(ownerID: UUID, request: VirtualDisplayRequest) async -> VirtualDisplayResolution
    func configure(
        ownerID: UUID,
        request: VirtualDisplayRequest,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> VirtualDisplayResolution
    func invalidateOwner(_ ownerID: UUID) async
    func release(ownerID: UUID) async -> DisplayReleaseReceipt
    func release(ownerID: UUID, deadline: ContinuousClock.Instant?) async -> DisplayReleaseReceipt
    func releaseIfAuthorized(
        ownerID: UUID,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> AuthorizedDisplayReleaseResult
    func releaseAll() async -> DisplayReleaseReceipt
    func releaseAll(deadline: ContinuousClock.Instant?) async -> DisplayReleaseReceipt
    func activeVirtualDisplayID(for ownerID: UUID) async -> UInt32?
    func activeVirtualDisplayAspect(for ownerID: UUID) async -> DisplayAspect?
}

public extension VirtualDisplayProviding {
    func configure(
        ownerID: UUID,
        request: VirtualDisplayRequest,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> VirtualDisplayResolution {
        guard isAuthorized() else {
            return .physicalDisplayRequired(.ownerInvalidated)
        }
        return await configure(ownerID: ownerID, request: request)
    }

    func release(ownerID: UUID, deadline _: ContinuousClock.Instant?) async -> DisplayReleaseReceipt {
        await release(ownerID: ownerID)
    }

    func releaseIfAuthorized(
        ownerID: UUID,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> AuthorizedDisplayReleaseResult {
        guard isAuthorized() else {
            return .unauthorized
        }
        return await .released(release(ownerID: ownerID))
    }

    func releaseAll(deadline _: ContinuousClock.Instant?) async -> DisplayReleaseReceipt {
        await releaseAll()
    }
}

public struct PhysicalDisplayOnly: VirtualDisplayProviding {
    public init() {}

    public func configure(ownerID _: UUID, request _: VirtualDisplayRequest) async -> VirtualDisplayResolution {
        .physicalDisplayRequired(.buildExcluded)
    }

    public func invalidateOwner(_: UUID) async {}

    public func release(ownerID _: UUID) async -> DisplayReleaseReceipt {
        .removed
    }

    public func releaseAll() async -> DisplayReleaseReceipt {
        .removed
    }

    public func activeVirtualDisplayID(for _: UUID) async -> UInt32? {
        nil
    }

    public func activeVirtualDisplayAspect(for _: UUID) async -> DisplayAspect? {
        nil
    }
}
