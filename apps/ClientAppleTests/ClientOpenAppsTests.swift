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

    @Test("In View-Only and with an older Mac, Open Apps says why it has no list [control:client-open-apps-reason]")
    func closedListGivesItsReason() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        await store.openResourceSheet()
        await store.requestOpenApps()
        try await ClientCareTestSupport.enqueueControl(
            .openApps(.apps(requestID: #require(store.openApps.listID), list([7]))),
            on: transport
        )
        try await wait(for: "the list") { store.openAppsPage == .list }
        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await wait(for: "View-Only") { store.inputBlockReason == .viewOnly }
        #expect(store.openAppsPage == .blocked(.macRefuses(.viewOnly, lockedMac: store.lockedMacStep)))
        let viewOnly = try await shownText(of: store)
        #expect(viewOnly.contains("Open Apps"), "\(viewOnly)")
        #expect(viewOnly.contains("Turn it off in Vetro on the Mac"), "\(viewOnly)")
        await store.disconnect(reason: "test complete")

        let (older, _) = try await ClientCareTestSupport.makeConnectedCareStore(
            features: .v1Baseline.subtracting(.groupedCleanup)
        )
        await older.openResourceSheet()
        #expect(older.openAppsPage == .olderMac)
        let olderMac = try await shownText(of: older)
        #expect(olderMac.contains("Open Apps"), "\(olderMac)")
        #expect(olderMac.contains("Update Vetro on this Mac"), "\(olderMac)")
        await older.disconnect(reason: "test complete")
    }

    @Test("On a locked Mac, Open Apps names the lock and asks for nothing [control:client-open-apps-locked]")
    func lockedMacShowsNoApps() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        func requests() async -> Int {
            await transport.sentControlMessages.count { if case .openApps = $0 { true } else { false } }
        }
        await store.openResourceSheet()
        await store.requestOpenApps()
        try await ClientCareTestSupport.enqueueControl(
            .openApps(.apps(requestID: #require(store.openApps.listID), list([7]))),
            on: transport
        )
        try await wait(for: "the list") { store.openAppsPage == .list }

        try await ClientCareTestSupport.enqueueControl(.inputBlock(.screenLocked), on: transport)
        try await wait(for: "the lock") { store.isMacLocked }
        let before = await requests()
        #expect(store.openAppsPage == .blocked(.macRefuses(.screenLocked, lockedMac: store.lockedMacStep)))
        #expect(!store.openAppsPage.asksTheMac)
        await store.requestOpenApps()
        await store.quitOpenApp(7)
        #expect(await requests() == before)
        let locked = try await shownText(of: store)
        #expect(!locked.contains("App 7"), "\(locked)")

        try await ClientCareTestSupport.enqueueControl(.inputBlock(nil), on: transport)
        try await wait(for: "the unlock") { store.openAppsPage == .list }
        await store.disconnect(reason: "test complete")
    }

    @Test("A refused list ends the wait with a message until the next list [control:client-open-apps-refused]")
    func refusedListEndsTheWait() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        await store.openResourceSheet()
        await store.requestOpenApps()
        #expect(store.openAppsPage == .loading)
        try await ClientCareTestSupport.enqueueControl(
            .openApps(.refused(requestID: #require(store.openApps.listID), .refusedNotReady)),
            on: transport
        )
        try await wait(for: "the message") { store.openAppsPage == .refused(.refusedNotReady) }

        await store.requestOpenApps()
        try await ClientCareTestSupport.enqueueControl(
            .openApps(.apps(requestID: #require(store.openApps.listID), list([7]))),
            on: transport
        )
        try await wait(for: "the list") { store.openAppsPage == .list }
        await store.disconnect(reason: "test complete")
    }

    private func wait(for label: String, _ condition: () async -> Bool) async throws {
        try await waitForClientCondition(timeout: .seconds(10), label: label, condition: condition)
    }

    private func shownText(of store: WorkspaceStore) async throws -> String {
        try await recognizeRenderedLines(in: ResourceSheetView(store: store, hostName: "Studio Mac") {})
            .map(\.text)
            .joined(separator: " ")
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
