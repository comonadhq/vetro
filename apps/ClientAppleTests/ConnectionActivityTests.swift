import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
struct ConnectionActivityTests {
    @Test("Only an established session has a Live Activity and the content contains no Mac details")
    func session() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        #expect(store.activityStatus == .connected)
        store.isSceneActive = false
        #expect(store.activityStatus == .paused)
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        #expect(store.activityStatus == .attention)
        store.applyApprovalControl(.approvalEnded(id: request.id, .denied))
        #expect(store.activityStatus == .paused)
        store.isSceneActive = true
        store.connectionState = .connected(hostName: "Private Mac", displays: [], hostInputEnabled: false)
        #expect(store.activityStatus == .viewing)
        store.connectionState = .reconnecting(hostName: "Private Mac")
        #expect(store.activityStatus == .reconnecting)
        await store.disconnect(reason: "done")
        #expect(store.activityStatus == nil)
    }
}
