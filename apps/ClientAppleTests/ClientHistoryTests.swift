import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The notification list names its Macs and opens them", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientHistoryTests {
    @Test("The start and the end of a Session name its Mac, also after a lost one [control:history-names-its-mac]")
    func sessionNamesItsMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        await store.disconnect(reason: "user disconnected")
        try await store.connect(to: phone.laptop)
        try await phone.wait("the next Session") { store.connectionState.isConnected }
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the end") { store.history.entries.count == 4 }

        let (studio, laptop) = (phone.studio.publicKeyHex, phone.laptop.publicKeyHex)
        #expect(store.history.entries.map(\.event) == [.disconnected, .connected, .disconnected, .connected])
        #expect(store.history.entries.map(\.peer) == [laptop, laptop, studio, studio])
        #expect(store.macNames == [studio: "Studio Mac", laptop: "MacBook Pro"])

        await store.removeHost(phone.studio)
        #expect(store.history.entries.map(\.peer) == [laptop, laptop])
        await phone.stop()
    }

    @Test("An end that comes after its Session still names the Mac [control:history-late-end]")
    func lateEndNamesTheMac() throws {
        let history = NotificationHistory()
        let request = try ApprovalRequest.sample()
        history.recordApproval(.approvalRequest(request), of: "studio")
        history.recordApproval(.approvalEnded(id: request.id, .withdrawn), of: nil)
        #expect(history.entries.map(\.peer) == ["studio", "studio"])
    }

    @Test("A request waits only while its Session is open")
    func openQuestionsNeedASession() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        #expect(store.openQuestions.isEmpty)
        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        store.handleIncomingMacPrompt(.permission)
        let handoff = try #require(store.screenState.handoff.id)
        #expect(store.openQuestions == [request.id, handoff])
        store.applyApprovalControl(.approvalEnded(id: request.id, .denied))
        #expect(store.openQuestions == [handoff])
        await phone.stop()
        #expect(store.openQuestions.isEmpty)
    }

    @Test("A finished row shows the details of its Mac and connects to nothing [control:history-tap]")
    func finishedRowShowsTheMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.history.record(.requested, of: "removed", reference: UUID())
        store.history.record(.denied, of: phone.studio.publicKeyHex, reference: UUID())
        let rows = rows(of: store)
        try #require(rows.count == 2)

        #expect(store.mac(of: rows[1]) == nil)
        store.openHistory(rows[1])
        #expect(store.openPage == nil)

        store.openHistory(rows[0])
        #expect(store.openPage == .macDetails(phone.studio))
        #expect(phone.shelf.last == nil)
        #expect(!store.connectionState.isConnected)
    }

    @Test("An alert that waits connects to its Mac and answers nothing [control:history-tap-alert]")
    func waitingAlertConnectsToItsMac() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        let request = try ApprovalRequest.sample()
        let row = try waitingAlert(request.id, of: phone.laptop, in: store)

        store.openHistory(row)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == phone.laptop.publicKeyHex)
        store.applyApprovalControl(.approvalRequest(request))
        #expect(store.approvalCard?.phase == .asking)
        #expect(!store.isApprovalPanelOpen)
        #expect(await !phone.sentMessages().contains { message in
            if case .approvalAnswer = message { true } else { false }
        })
        await phone.stop()
    }

    @Test("With App Lock closed, a tap connects only after the unlock [control:history-tap-locked]")
    func tapWaitsForAppLock() async throws {
        let phone = try await SessionPhone.start(isLocked: true)
        let store = phone.store
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        try #require(store.faceIDLockController.isLocked)

        try store.openHistory(waitingAlert(UUID(), of: phone.laptop, in: store))
        try await phone.wait("the tap") { store.surfaceLaunchCoordinator.pendingRequest != nil }
        #expect(phone.shelf.last == nil)
        #expect(!store.connectionState.isConnected)

        #expect(await store.unlockWithFaceID())
        try await phone.wait("the Session") { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == phone.laptop.publicKeyHex)
        await phone.stop()
    }

    private func rows(of store: WorkspaceStore) -> [HistoryRow] {
        HistoryRow.rows(of: store.history.entries, waiting: store.openQuestions, at: .now)
    }

    private func waitingAlert(_ id: UUID, of mac: PairedHostRecord, in store: WorkspaceStore) throws -> HistoryRow {
        store.history.record(.alert, of: mac.publicKeyHex, reference: id, until: .now.addingTimeInterval(60))
        let row = try #require(rows(of: store).first)
        try #require(row.state == .waiting)
        return row
    }
}
