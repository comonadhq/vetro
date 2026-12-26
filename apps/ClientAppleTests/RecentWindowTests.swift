import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("One tap opens a Mac window", .serialized)
struct RecentWindowTests {
    @Test("Seven windows of three apps give four rows, and each app has one [control:recent-windows-four]")
    func fourRowsHoldEachApp() throws {
        let titles = [
            ("A", "Mail"),
            ("B", "Mail"),
            ("C", "Mail"),
            ("D", "Editor"),
            ("E", "Editor"),
            ("F", "Web"),
            ("G", "Web")
        ]
        let windows = try titles.enumerated().map { index, item in
            try RecentWindow(WindowDescriptor(
                identity: WindowIdentity(windowID: UInt32(index + 1), ownerPID: 9, catalogRevision: 1),
                title: item.0,
                applicationName: item.1,
                bundleID: "com.example.\(item.1.lowercased())",
                availability: .visible
            ))
        }
        let recent = RecentWindows(all: windows, frontApp: "com.example.editor", atUnixSeconds: 0)
        #expect(recent.shown.map(\.title) == ["D", "A", "B", "F"])
        #expect(RecentWindows(all: Array(windows.prefix(2)), frontApp: nil, atUnixSeconds: 0).shown.count == 2)
    }

    @Test("The windows of a Mac leave five minutes after its Session [control:recent-windows-expire]")
    func windowsLeaveAfterFiveMinutes() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        phone.clock.advance(by: 4000)
        await phone.store.disconnect(reason: "user disconnected")
        await phone.store.checkMacs()
        #expect(phone.store.recentWindows(of: phone.studio)?.shown.map(\.title) == ["Notes"])

        phone.clock.advance(by: 299)
        await phone.store.checkMacs()
        #expect(phone.store.recentWindows(of: phone.studio) != nil)
        phone.clock.advance(by: 1)
        await phone.store.checkMacs()
        #expect(phone.store.firstScreen.windows.isEmpty)
    }

    @Test("The windows of a Mac also leave during a Session with another Mac [control:recent-windows-other-mac]")
    func windowsLeaveDuringAnotherSession() async throws {
        let phone = try await SessionPhone.start()
        phone.store.firstScreen.windowsLife = .milliseconds(200)
        try await phone.openSessionWithWindows()
        await phone.store.disconnect(reason: "user disconnected")
        phone.clock.advance(by: 300)
        phone.store.openMac(phone.laptop)
        try await phone.wait("the other Mac") { phone.store.connectionState.isConnected }
        try await phone.wait("no title of the first Mac") {
            phone.store.firstScreen.windows[phone.studio.publicKeyHex] == nil
        }
        await phone.stop()
    }

    @Test("A removed Mac leaves no window title, also not for the widget [control:recent-windows-forget]")
    func removedMacLeavesNoTitle() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        await phone.store.disconnect(reason: "user disconnected")
        let saved = try JSONEncoder().encode(phone.store.widgetSnapshotStore.loadRecovering())
        #expect(saved.range(of: Data("Notes".utf8)) == nil)
        await phone.store.removeHost(phone.studio)
        #expect(phone.store.firstScreen.windows.isEmpty)
    }

    @Test("Remove Mac ends only the wait for its own Mac [control:recent-windows-other-wait]", arguments: [false, true])
    func removeMacEndsOnlyItsOwnWait(removesTheWantedMac: Bool) async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        await phone.store.removeHost(removesTheWantedMac ? phone.studio : phone.laptop)
        #expect((phone.store.firstScreen.wanted == nil) == removesTheWantedMac)
        await phone.stop()
    }

    @Test("The phone asks for no list while the person or the Mac is busy [control:recent-windows-requests]")
    func noListWhileBusy() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        let before = await phone.lists().count

        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        await phone.store.askForRecentWindows()
        phone.store.displayFocusState.isDisplayFocusSheetPresented = false
        for reason in [InputBlockReason.screenRecordingMissing, .sharingStopped, .screenLocked] {
            phone.store.handleIncomingInputBlock(reason)
            await phone.store.askForRecentWindows()
        }
        phone.store.handleIncomingInputBlock(.passwordField)
        phone.store.displayFocusState.pendingRequestID = UUID()
        await phone.store.askForRecentWindows()
        phone.store.displayFocusState.pendingRequestID = nil
        #expect(await phone.lists().count == before)

        try await phone.receive(.frontmostApp(FrontmostAppBundleID("com.example.mail")))
        try await phone.wait("one list for the new app") { await phone.lists().count == before + 1 }
        await phone.stop()
    }

    @Test("The search finds each window, and a function names its Mac [control:first-screen-search-windows]")
    func searchFindsWindowsAndFunctions() throws {
        let macs = [SessionPhone.mac("Studio Mac", key: "a"), SessionPhone.mac("MacBook Pro", key: "b")]
        let hits = try ["Report", "Mail", "Budget", "Notes", "Trip"].enumerated().map { index, title in
            try WindowHit(
                window: RecentWindow(WindowDescriptor(
                    identity: WindowIdentity(windowID: UInt32(index + 1), ownerPID: 9, catalogRevision: 1),
                    title: title,
                    applicationName: "Editor",
                    bundleID: nil,
                    availability: .visible
                )),
                mac: macs[0]
            )
        }
        let trip = FirstScreenSearch(query: "trip edit", macs: macs, windows: hits, facts: FunctionFacts())
        #expect(trip.windows.map(\.window.title) == ["Trip"])
        #expect(FirstScreenSearch(query: " ", macs: macs, windows: hits, facts: FunctionFacts()).isEmpty)

        let lock = FunctionResults(query: "lock mac", macs: macs, facts: FunctionFacts())
        #expect(lock.now.map(\.id) == ["lockMac"])
        #expect(lock.inSession.map(\.id) == ["unlockMac"])
        #expect(lock.all.allSatisfy { $0.hits.map(\.mac) == macs && $0.block == nil })
        let ended = FunctionResults(query: "lock mac", macs: macs, facts: FunctionFacts(hasPlan: false))
        #expect(ended.all.allSatisfy { $0.block == .needsPlan })
    }
}

extension RecentWindowTests {
    @Test("An open Windows sheet waits for the list of the wanted window [control:open-window-open-sheet]")
    func openSheetWaitsForTheWantedWindow() async throws {
        let phone = try await SessionPhone.start()
        let notes = try phone.window(501, "Notes", app: "Editor", revision: 9)
        phone.store.openMac(phone.studio, at: .window(RecentWindow(notes)))
        try await phone.waitForList()
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.answerList([], revision: 9)
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.loadWindows()
        try await phone.receive(.inputBlock(nil))
        try await phone.wait("the next list") { await phone.lists().count == 2 }
        phone.store.reportedWindowBlockChanged()
        #expect(phone.store.windows.listID == nil)

        try await phone.answerList([], revision: 10)
        try await phone.wait("the end of the wish") { phone.store.firstScreen.wanted == nil }
        phone.store.loadWindows()
        #expect(phone.store.windows.listID != nil)
        await phone.stop()
    }

    @Test("A locked Mac sends no names, and the first screen keeps its rows")
    func lockedMacKeepsTheRows() async throws {
        let phone = try await SessionPhone.start()
        try await phone.openSessionWithWindows()
        try await phone.receive(.inputBlock(.screenLocked))
        try await phone.receive(.windowList(requestID: UUID(), catalogRevision: 2, windows: []))
        try await phone.wait("the empty list") { phone.store.displayFocusState.windowCatalogRevision == 2 }
        #expect(phone.store.firstScreen.windows[phone.studio.publicKeyHex]?.all.count == 1)
        await phone.stop()
    }
}
