import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Late answers about the picture", .timeLimit(.minutes(1)))
@MainActor
struct ClientLateSurfaceTests {
    @Test("A late answer with a newer picture counts when nothing waits [control:client-late-surface]")
    func lateAnswerWithANewerPictureCounts() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test end") } }
        let start = store.displayFocusState.lastNonZeroRevision ?? 0
        func answer(display: UInt32, revision: UInt64, to request: UUID) throws {
            try store.applySurfaceChanged(SurfaceOutcome(
                requestID: request,
                surfaceRevision: revision,
                surface: .display(makeDisplayInfo(id: display, width: 640, height: 360))
            ))
        }

        try answer(display: 3, revision: start + 2, to: UUID())
        #expect(store.activeDisplayID == 3)
        #expect(store.displayFocusState.lastNonZeroRevision == start + 2)
        try answer(display: 2, revision: start + 1, to: UUID())
        #expect(store.activeDisplayID == 3)

        await store.selectDisplay(2)
        let waiting = try #require(store.displayFocusState.pendingRequestID)
        try answer(display: 1, revision: start + 3, to: UUID())
        #expect(store.activeDisplayID == 3)
        #expect(store.displayFocusState.pendingRequestID == waiting)
    }
}
