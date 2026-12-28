import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
struct ConnectionActivityTests {
    @Test("An approval in the background stays current only until its own deadline", arguments: [UInt8(20), 120])
    func approvalDeadline(seconds: UInt8) async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        store.isSceneActive = false
        let start = ContinuousClock.now
        let date = Date(timeIntervalSinceReferenceDate: 2500)
        let request = try ApprovalRequest.sample(seconds: seconds)
        store.approvals.inbox.receive(request, at: start)
        let update = try #require(store.activityUpdate)
        let sent = update.content(at: start + .seconds(7), date: date)
        #expect(sent.state == .attention)
        #expect(sent.staleDate == date.addingTimeInterval(Double(seconds) - 9))
        await store.disconnect(reason: "done")
    }

    @Test("Replacing a foreground request changes the deadline even when the status stays the same")
    func replacement() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        let start = ContinuousClock.now
        let date = Date(timeIntervalSinceReferenceDate: 2500)
        let first = try ApprovalRequest.sample(seconds: 20)
        store.approvals.inbox.receive(first, at: start)
        let earlier = try #require(store.activityUpdate)
        #expect(earlier.content(at: start, date: date).staleDate == date.addingTimeInterval(18))
        #expect(earlier.content(at: start + .seconds(19), date: date).staleDate == date)
        try store.approvals.inbox.receive(.sample(seconds: 120), at: start)
        store.approvals.inbox.receiveEnd(of: first.id, .denied)
        store.approvals.inbox.close(first.id, at: start)
        let later = try #require(store.activityUpdate)
        #expect(earlier.status == later.status)
        #expect(earlier != later)
        #expect(later.content(at: start, date: date).staleDate == date.addingTimeInterval(118))
        await store.disconnect(reason: "done")
    }

    @Test("Only an established session has a Live Activity and the content contains no Mac details")
    func session() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        let date = Date(timeIntervalSinceReferenceDate: 2500)
        #expect(store.activityStatus == .connected)
        #expect(store.activityUpdate?.content(date: date).staleDate == date.addingTimeInterval(180))
        store.isSceneActive = false
        #expect(store.activityStatus == .paused)
        #expect(store.activityUpdate?.content(date: date).staleDate == date.addingTimeInterval(60))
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
        #expect(store.activityUpdate == nil)
    }
}
