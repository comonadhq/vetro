import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Client Open Apps")
@MainActor
struct ClientOpenAppsTests {
    @Test("Rows keep their order, and a closed app stays in its place [control:client-open-apps-rows]")
    func rowsKeepTheirOrder() throws {
        var state = ClientOpenAppsState()
        try state.receive(list([1, 2, 3]))
        try state.receive(list([3, 1]))
        #expect(state.rows.map(\.id) == [1, 2, 3])
        #expect(state.rows.map(\.state) == [.open, .closed, .open])
        try state.receive(list([4, 3, 1], memory: 9000))
        #expect(state.rows.map(\.id) == [1, 2, 3, 4])
        #expect(state.rows.map(\.app.memoryBytes) == [9000, 2, 9000, 9000])
        try state.receive(list([1, 2, 3, 4]))
        #expect(state.rows.map(\.state) == [.open, .open, .open, .open])
    }

    @Test("The phone asks for the open apps only while Mac Resources is open")
    func closedSheetAsksForNothing() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        await store.openResourceSheet()
        await store.requestOpenApps()
        await store.closeResourceSheet()
        await store.requestOpenApps()
        let requests = await transport.sentControlMessages.filter {
            if case .openApps(.list) = $0 { true } else { false }
        }
        #expect(requests.count == 1)
        #expect(store.openApps == ClientOpenAppsState())
        await store.disconnect(reason: "test complete")
    }

    @Test("Quit sends one request and shows how it ended [control:client-open-apps-quit]", arguments: [
        (OpenAppQuitOutcome.quit, ClientOpenAppsState.RowState.closed),
        (.stillOpen, .stillOpen),
        (.notInTheList, .closed),
        (.cannotQuit, .stillOpen)
    ])
    func quitShowsItsEnd(outcome: OpenAppQuitOutcome, state: ClientOpenAppsState.RowState) async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        await store.openResourceSheet()
        await store.requestOpenApps()
        let listID = try #require(store.openApps.listID)
        try await ClientCareTestSupport.enqueueControl(
            .openApps(.apps(requestID: listID, list([7, 8]))),
            on: transport
        )
        try await ClientCareTestSupport.waitUntilCareCondition { store.openApps.rows.count == 2 }

        let quit = Task { await store.quitOpenApp(7) }
        try await ClientCareTestSupport.waitUntilCareCondition { store.openApps.quits.count == 1 }
        await store.quitOpenApp(7)
        let id = try #require(store.openApps.quits.first?.key)
        try await ClientCareTestSupport.enqueueControl(
            .openApps(.quitResult(requestID: id, outcome)),
            on: transport
        )
        try await ClientCareTestSupport.waitUntilCareCondition { store.openApps.rows.first?.state == state }
        let requests = await transport.sentControlMessages.filter {
            if case .openApps(.quit) = $0 { true } else { false }
        }
        #expect(requests == [.openApps(.quit(requestID: id, processID: 7))])
        quit.cancel()
        await store.disconnect(reason: "test complete")
    }

    private func list(_ ids: [Int32], memory: UInt64? = nil) throws -> OpenAppList {
        try OpenAppList(ids.map { id in
            try OpenApp(
                processID: id,
                name: "App \(id)",
                bundleID: nil,
                memoryBytes: memory ?? UInt64(id),
                canQuit: true
            )
        })
    }
}
