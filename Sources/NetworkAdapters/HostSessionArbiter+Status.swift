import CoreProtocol
import Foundation

public extension HostSessionArbiter {
    typealias StatusHandler = @Sendable () async -> HostResourceSnapshot?

    static let maxConcurrentStatusRequests = 4

    func setStatusHandler(_ handler: StatusHandler?) {
        statusHandler = handler
    }

    internal func authenticateStatusPeer(
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        try await answerShortRequest(
            .status,
            places: Self.maxConcurrentStatusRequests,
            noiseMessage1: noiseMessage1,
            routeContext: routeContext,
            on: channel
        )
    }

    internal func readStatus(requestID: UUID) async -> HostStatusMessage {
        guard let reading = await statusHandler?() else {
            return .notReady(requestID: requestID)
        }
        return .reading(requestID: requestID, reading)
    }
}
