import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@Suite("Client Windows", .timeLimit(.minutes(1)))
@MainActor
struct ClientWindowsTests {
    @Test("The list starts with the windows on the shown display and keeps their order [control:client-windows-list]")
    func listStartsWithTheShownDisplay() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [2, 1, 1])
        #expect(phone.store.shownWindows.map(\.id) == [12, 13, 11])
        #expect(phone.store.shownWindows.map(\.isHere) == [true, true, false])
        #expect(phone.store.windows.board?.pair.map(\.identity.windowID) == [11, 12])
    }

    @Test("One, Two and a row send the windows that the sheet shows [control:client-windows-tap]", arguments: [
        ("one", WindowArrangement.one(WindowPhone.identity(11))),
        ("two", .two(WindowPhone.identity(11), WindowPhone.identity(12))),
        ("near row", .one(WindowPhone.identity(12))),
        ("far row", .bringHere(WindowPhone.identity(11)))
    ])
    func tapSendsTheShownWindows(tap: String, arrangement: WindowArrangement) async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [2, 1, 1])
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.setZoomScale(2)
        switch tap {
        case "one": phone.store.tapOneWindow()
        case "two": phone.store.tapTwoWindows()
        case "near row": phone.store.tapWindow(phone.store.shownWindows[0])
        default: phone.store.tapWindow(phone.store.shownWindows[2])
        }
        let request = try await phone.nextArrangement()
        #expect(request.displayID == 1)
        #expect(request.arrangement == arrangement)
        phone.store.tapOneWindow()

        try await phone.answer(request.id, .done)
        try await waitForClientCondition { phone.store.windows.arranging == nil }
        #expect(!phone.store.displayFocusState.isDisplayFocusSheetPresented)
        #expect(phone.store.cursorState.zoomScale == 1)
        #expect(phone.store.windows.doneCount == 1)
        #expect(await phone.arrangements().count == 1)
    }

    @Test("A choice in a row of Two changes that half, and the other window swaps both [control:client-windows-half]")
    func choiceChangesOneHalf() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1], layout: .two(11, 12))
        let board = try #require(phone.store.windows.board)
        let ids = (11 ... 13).map { WindowPhone.identity($0) }
        #expect(board.pair(replacing: 0, with: ids[2]) == .two(ids[2], ids[1]))
        #expect(board.pair(replacing: 1, with: ids[2]) == .two(ids[0], ids[2]))
        #expect(board.pair(replacing: 0, with: ids[1]) == .two(ids[1], ids[0]))
        #expect(board.pair(replacing: 0, with: ids[0]) == nil)

        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.chooseWindow(ids[2], forHalf: 1)
        let request = try await phone.nextArrangement()
        try await phone.answer(request.id, .done)
        try await waitForClientCondition { phone.store.windows.listID != nil }
        #expect(phone.store.displayFocusState.isDisplayFocusSheetPresented)
    }

    @Test("A window that the Mac cannot move shows alone with the reason [control:client-windows-refused]", arguments: [
        (WindowRefusal.cannotMove, "macOS does not let Vetro move Mail. Move the window on the Mac." as String?),
        (.notAllowed, "Vetro cannot control Mail. Open Vetro on the Mac and allow control of all apps."),
        (.notResponding, "Mail does not respond. Look at the Mac."),
        (.tooLarge, nil)
    ])
    func refusedWindowShowsAlone(refusal: WindowRefusal, text: String?) async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.tapOneWindow()
        let request = try await phone.nextArrangement()
        try await phone.answer(request.id, .refused(refusal, windowID: 11))
        try await waitForClientCondition { await phone.focusedWindows() == [WindowPhone.identity(11)] }
        #expect(!phone.store.displayFocusState.isDisplayFocusSheetPresented)
        try await waitForClientCondition {
            phone.store.displayFocusState.surfaceNoticeBanner.map { String(localized: $0) } == text
        }
    }

    @Test("When Two fails, the sheet stays, names the reason and loads a new list [control:client-windows-two-refused]")
    func refusedPairStaysInTheSheet() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.tapTwoWindows()
        let request = try await phone.nextArrangement()
        try await phone.answer(request.id, .refused(.tooLarge, windowID: 12))
        try await waitForClientCondition { phone.store.windows.listID != nil }
        #expect(phone.store.windows.problem == .refused(.tooLarge, app: "Safari"))
        #expect(phone.store.displayFocusState.isDisplayFocusSheetPresented)
        try await phone.answerList(displays: [1, 1, 1])
        #expect(phone.store.windows.problem == .refused(.tooLarge, app: "Safari"))
        #expect(await phone.focusedWindows().isEmpty)
    }

    @Test("From one window alone, the phone first shows the last display [control:client-windows-from-window]")
    func comesBackToTheDisplayFirst() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        try await phone.showWindowAlone(13)
        phone.store.tapTwoWindows()
        try await waitForClientCondition {
            phone.store.displayFocusState.pendingRequestKind == .selectDisplay(1)
        }
        #expect(await phone.arrangements().isEmpty)
        let select = try #require(phone.store.displayFocusState.pendingRequestID)
        try await phone.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: makeDisplayInfo(id: 1, width: 320, height: 180), surfaceRevision: 3, requestID: select
        ))
        #expect(try await phone.nextArrangement().displayID == 1)
    }

    @Test("In View-Only, a tap shows the window alone and moves nothing [control:client-windows-view-only]")
    func viewOnlyShowsTheWindowAlone() async throws {
        let phone = try await WindowPhone.start(inputEnabled: false)
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 2])
        #expect(phone.store.windowBlock == .viewOnly)
        #expect(!phone.store.hidesWindowNames)
        phone.store.tapTwoWindows()
        phone.store.tapWindow(phone.store.shownWindows[2])
        try await waitForClientCondition { await phone.focusedWindows() == [WindowPhone.identity(13)] }
        #expect(await phone.arrangements().isEmpty)
    }

    @Test("With an older Mac, the old list works and a tap shows the window alone [control:client-windows-old-mac]")
    func olderMacKeepsTheOldList() async throws {
        let phone = try await WindowPhone.start(features: .v1Baseline.subtracting(.windowArrangement))
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        phone.store.loadWindows()
        try await waitForClientCondition { phone.store.displayFocusState.pendingWindowListRequestID != nil }
        let list = try #require(phone.store.displayFocusState.pendingWindowListRequestID)
        try await phone.receive(.windowList(
            requestID: list,
            catalogRevision: 4,
            windows: [WindowPhone.descriptor(11)]
        ))
        try await waitForClientCondition { phone.store.shownWindows.count == 1 }
        phone.store.tapWindow(phone.store.shownWindows[0])
        try await waitForClientCondition { await phone.focusedWindows() == [WindowPhone.identity(11)] }
        #expect(await phone.windowMessages().isEmpty)
    }

    @Test("After the last display went away, a tap shows one that exists [control:client-windows-lost-display]")
    func lostDisplayIsReplaced() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [2, 2, 2])
        phone.store.displayFocusState.lastDisplayID = 77
        try await phone.showWindowAlone(13)
        phone.store.tapOneWindow()
        try await waitForClientCondition {
            phone.store.displayFocusState.pendingRequestKind == .selectDisplay(1)
        }
    }

    @Test("When the display switch gets no answer, the tool is free again and says so [control:client-windows-free]")
    func lostSwitchEndsTheWork() async throws {
        let phone = try await WindowPhone.start(surfaceTimeout: .milliseconds(60))
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        try await phone.showWindowAlone(13)
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.tapTwoWindows()
        try await waitForClientCondition { phone.store.windows.arranging == nil }
        #expect(phone.store.windows.problem == .arrangementNoAnswer)
        #expect(await phone.arrangements().isEmpty)
    }

    @Test("A late or failed move keeps its line when the new list arrives [control:client-windows-late]")
    func lateMoveKeepsItsLine() async throws {
        let phone = try await WindowPhone.start(arrangeLimit: .milliseconds(40))
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.tapTwoWindows()
        try await waitForClientCondition { phone.store.windows.problem == .arrangementNoAnswer }
        try await phone.answerList(displays: [1, 1, 1])
        #expect(phone.store.windows.problem == .arrangementNoAnswer)
    }

    @Test("When the sheet is closed, the reason shows over the picture and not at the next open")
    func closedSheetShowsTheReason() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        phone.store.tapTwoWindows()
        let request = try await phone.nextArrangement()
        try await phone.answer(request.id, .refused(.tooLarge, windowID: 11))
        try await waitForClientCondition { phone.store.displayFocusState.surfaceNoticeBanner != nil }
        let text = phone.store.displayFocusState.surfaceNoticeBanner.map { String(localized: $0) }
        #expect(text == "Mail is too large for this display. Choose a smaller window.")
        #expect(phone.store.windows.problem == nil)
    }

    @Test("After an unlock, the sheet asks for the list, and an old reason goes away [control:client-windows-unlock]")
    func unlockLoadsTheList() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        phone.store.loadWindows()
        try await phone.answerList(.blocked(.screenLocked))
        phone.store.productivity.windows.problem = .blocked(.viewOnly)
        phone.store.reportedWindowBlockChanged()
        #expect(phone.store.windows.problem == nil)
        try await phone.answerList(displays: [1, 1, 1])
        #expect(phone.store.windowBlock == nil)
        #expect(phone.store.shownWindows.count == 3)
    }

    @Test("Each half has the name of its side")
    func halvesHaveNames() {
        let names = [(TwoWindowSplit.sideBySide, 0), (.sideBySide, 1), (.stacked, 0), (.stacked, 1)].map {
            String(localized: WindowHalfRow.sideName(split: $0.0, half: $0.1))
        }
        #expect(names == ["Left half", "Right half", "Top half", "Bottom half"])
    }

    @Test("No answer in time gives a clear message, and Try Again asks again [control:client-windows-no-answer]")
    func noAnswerCanTryAgain() async throws {
        let phone = try await WindowPhone.start(limit: .milliseconds(30))
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        phone.store.loadWindows()
        try await waitForClientCondition { phone.store.windows.problem == .noAnswer }
        phone.store.loadWindows()
        try await waitForClientCondition { await phone.windowMessages().count == 2 }
    }

    @Test("When the phone locks, the names go away and the sheet stays closed [control:client-windows-lock]")
    func lockForgetsTheNames() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.tapTwoWindows()
        let request = try await phone.nextArrangement()
        phone.store.hideWindowsForLock()
        #expect(phone.store.shownWindows.isEmpty)
        #expect(!phone.store.displayFocusState.isDisplayFocusSheetPresented)
        try await phone.answer(request.id, .refused(.cannotMove, windowID: 11))
        try await waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 77)
        #expect(phone.store.windows == ClientWindowsState())
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
    }

    @Test("A locked Mac sends its reason, and the sheet shows no name")
    func lockedMacShowsNoNames() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        phone.store.loadWindows()
        try await phone.answerList(.blocked(.screenLocked))
        #expect(phone.store.windowBlock == .screenLocked)
        #expect(phone.store.hidesWindowNames)
        #expect(phone.store.shownWindows.isEmpty)
    }

    @Test("Two windows of one app show their titles, and two apps show their names")
    func namesTellTheWindowsApart() throws {
        let english = Locale(identifier: "en_GB")
        let mail = try WindowPhone.descriptor(11)
        let safari = try WindowPhone.descriptor(12)
        #expect(WindowNames.text(for: [mail, safari], locale: english) == "Mail and Safari")
        let second = try WindowPhone.descriptor(14, title: "Drafts", app: "Mail")
        #expect(WindowNames.text(for: [mail, second], locale: english) == "Inbox and Drafts")
    }

    @Test("The title of two windows follows the shape of the display [control:windows-titles]")
    func titleOfTwoFollowsTheShape() {
        let titles = [CGSize(width: 1440, height: 900), CGSize(width: 514, height: 960)].map { shape in
            String(localized: WindowPicturesCard.titleOfTwo(TwoWindowSplit(width: shape.width, height: shape.height)))
        }
        #expect(titles == ["Side by Side", "One Above the Other"])
    }

    @Test("Each display has one line that tells it apart [control:windows-display-line]")
    func displaysHaveOneLine() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        let displays = [(UInt32(1), UInt16(1440)), (2, 2560), (77, 514)].map { id, width in
            DisplayDescriptor(id: id, name: "Display \(id)", width: width, height: 960, scaleFactor: 2)
        }
        phone.store.applyDisplaysUpdated(displays)
        phone.store.deviceDisplay.vetroDisplayID = 77
        #expect(displays.map(phone.store.line) == [
            "Shown now", "2560 x 960", "In the shape of this \(ThisDevice.name)"
        ])
        #expect(displays.map(phone.store.listedName) == ["Display 1", "Display 2", "Vetro Display"])
    }

    @Test("The picture has the shape of the display and stays in its box")
    func pictureHasTheDisplayShape() {
        #expect(WindowPicture.size(of: CGSize(width: 2560, height: 1440)) == CGSize(width: 110, height: 61.875))
        #expect(WindowPicture.size(of: CGSize(width: 960, height: 1920)) == CGSize(width: 36, height: 72))
        #expect(WindowPicture.size(of: .zero) == CGSize(width: 110, height: 72))
    }
}

extension ClientWindowsTests {
    @Test("The answer to an old request changes nothing [control:client-windows-old-answer]")
    func oldAnswerIsIgnored() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        phone.store.loadWindows()
        let old = try #require(phone.store.windows.listID)
        phone.store.loadWindows()
        let new = try #require(phone.store.windows.listID)
        #expect(new != old)
        try await phone.receive(.windows(.listed(requestID: old, .blocked(.screenLocked))))
        try await waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 78)
        #expect(phone.store.windows.listID == new && phone.store.windows.problem == nil)
    }

    @Test("When a different display comes back, the Mac moves nothing [control:client-windows-other-display]")
    func otherDisplayStopsTheMove() async throws {
        let phone = try await WindowPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test end") } }
        try await phone.load(displays: [1, 1, 1])
        try await phone.showWindowAlone(13)
        phone.store.displayFocusState.isDisplayFocusSheetPresented = true
        phone.store.tapTwoWindows()
        try await waitForClientCondition { phone.store.displayFocusState.pendingRequestKind == .selectDisplay(1) }
        let select = try #require(phone.store.displayFocusState.pendingRequestID)
        try await phone.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: makeDisplayInfo(id: 2, width: 320, height: 180), surfaceRevision: 3, requestID: select
        ))
        try await waitForClientCondition { phone.store.windows.arranging == nil }
        #expect(phone.store.windows.problem == .displayGone)
        #expect(await phone.arrangements().isEmpty)
    }
}

private struct SentArrangement {
    let id: UUID
    let displayID: UInt32
    let arrangement: WindowArrangement
}

@MainActor
private struct WindowPhone {
    let store: WorkspaceStore
    let transport: ScriptedDisplayFocusTransport

    static func start(
        inputEnabled: Bool = true,
        features: ProtocolFeatureSet = .v1Baseline,
        limit: Duration = .seconds(5),
        arrangeLimit: Duration = .seconds(10),
        surfaceTimeout: Duration = .seconds(5)
    ) async throws -> Self {
        let fixture = try await makeDisplayFocusClientFixture(
            inputEnabled: inputEnabled,
            surfaceRequestTimeout: surfaceTimeout,
            features: features,
            productivityConfig: ClientProductivityConfiguration(
                windowAnswerLimit: limit,
                windowArrangeLimit: arrangeLimit
            )
        )
        return Self(store: fixture.store, transport: fixture.transport)
    }

    nonisolated static func identity(_ id: UInt32) -> WindowIdentity {
        guard let identity = try? WindowIdentity(windowID: id, ownerPID: 400, catalogRevision: 4) else {
            preconditionFailure("The sample identity is not valid")
        }
        return identity
    }

    static func descriptor(_ id: UInt32, title: String? = nil, app: String? = nil) throws -> WindowDescriptor {
        let names = [11: ("Inbox", "Mail"), 12: ("Apple", "Safari"), 13: ("Notes", "Notes")]
        let known = names[Int(id)] ?? ("Window", "App")
        return try WindowDescriptor(
            identity: identity(id),
            title: title ?? known.0,
            applicationName: app ?? known.1,
            bundleID: nil,
            availability: .visible
        )
    }

    func load(displays: [UInt32], layout: WindowLayout = .none) async throws {
        store.loadWindows()
        try await answerList(displays: displays, layout: layout)
    }

    func answerList(displays: [UInt32], layout: WindowLayout = .none) async throws {
        let windows = try displays.enumerated().map { index, display in
            try BoardWindow(window: Self.descriptor(UInt32(11 + index)), displayID: display)
        }
        try await answerList(.board(WindowBoard(revision: 4, layout: layout, windows: windows)))
    }

    func answerList(_ answer: WindowBoardAnswer) async throws {
        let id = try #require(store.windows.listID)
        try await receive(.windows(.listed(requestID: id, answer)))
        try await waitForClientCondition { store.windows.listID == nil }
    }

    func showWindowAlone(_ id: UInt32) async throws {
        let window = try WindowSurfaceInfo(
            identity: Self.identity(id),
            title: "Notes",
            applicationName: "Notes",
            width: 1200,
            height: 800,
            scaleFactor: 2
        )
        let outcome = try SurfaceOutcome(requestID: nil, surfaceRevision: 2, surface: .window(window))
        try await receive(.surfaceChanged(outcome))
        try await waitForClientCondition { store.focusedWindowInfo != nil }
    }

    func answer(_ id: UUID, _ outcome: WindowArrangeOutcome) async throws {
        try await receive(.windows(.arranged(requestID: id, outcome)))
    }

    func receive(_ message: ControlMessage) async throws {
        try await transport.enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    func nextArrangement() async throws -> SentArrangement {
        try await waitForClientCondition { await !arrangements().isEmpty }
        return try #require(await arrangements().last)
    }

    func windowMessages() async -> [WindowsMessage] {
        await transport.sentControlMessages.compactMap {
            if case let .windows(message) = $0 { message } else { nil }
        }
    }

    func arrangements() async -> [SentArrangement] {
        await windowMessages().compactMap {
            guard case let .arrange(id, displayID, arrangement) = $0 else {
                return nil
            }
            return SentArrangement(id: id, displayID: displayID, arrangement: arrangement)
        }
    }

    func focusedWindows() async -> [WindowIdentity] {
        await transport.sentControlMessages.compactMap {
            if case let .focusWindow(_, identity) = $0 { identity } else { nil }
        }
    }
}
