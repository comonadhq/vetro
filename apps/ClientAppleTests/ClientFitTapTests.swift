import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("A tap on a window while a new list is on its way", .timeLimit(.minutes(1)))
@MainActor
struct ClientFitTapTests {
    @Test(
        "The tap waits for the list and moves the window with its new name [control:client-fit-window-new-name]",
        arguments: [false, true]
    )
    func tapWaitsForTheNewList(closesTheSheet: Bool) async throws {
        let phone = try await phoneWithAListOnItsWay()
        let row = try #require(phone.store.shownWindows.first { $0.id == 12 })
        phone.store.tapWindow(row)
        await phone.settle()
        #expect(phone.store.windows.arranging?.work == .row(12))
        #expect(await phone.arrangedWindows().isEmpty)
        if closesTheSheet {
            phone.store.closeWindows()
            phone.store.displayFocusState.isDisplayFocusSheetPresented = false
            await phone.store.askForRecentWindows()
            #expect(await !phone.asksForTheOldList())
        }

        await phone.transport.answerWindows([12, 11])
        try await phone.wait { phone.store.windows.doneCount == 1 }
        let sent = await phone.arrangedWindows()
        #expect(sent.map(\.key) == [row.window.identity.key])
        #expect(sent.first != row.window.identity)
        #expect(phone.notice == nil)
        await phone.stop()
    }

    @Test(
        "Without the window or the list, the tap ends with the reason [control:client-fit-window-no-list]",
        arguments: NoList.allCases
    )
    func tapEndsWithTheReason(cause: NoList) async throws {
        let phone = try await phoneWithAListOnItsWay(answerLimit: cause == .noAnswer ? .milliseconds(250) : .seconds(5))
        let row = try #require(phone.store.shownWindows.first { $0.id == 12 })
        phone.store.tapWindow(row)
        #expect(phone.store.windows.arranging != nil)
        switch cause {
        case .windowGone: await phone.transport.answerWindows([11])
        case .blocked: await phone.transport.answerWindows { _ in .blocked(.sharingStopped) }
        case .noAnswer: break
        }
        try await phone.wait { phone.store.windows.arranging == nil }
        #expect(phone.notice == String(localized: cause.problem.message))
        #expect(await phone.arrangedWindows().isEmpty)
        await phone.stop()
    }

    @Test("Two windows keep their sides with the names of the new list [control:client-windows-new-names]")
    func twoWindowsKeepTheirSides() throws {
        let board = try SampleWindows.board([12, 11], revision: 9)
        let old = try [11, 12, 13].map { try SampleWindows.identity($0, revision: 4) }
        let new = try [11, 12].map { try SampleWindows.identity($0, revision: 9) }
        #expect(board.withNewNames(.two(old[0], old[1])) == .two(new[0], new[1]))
        #expect(board.withNewNames(.bringHere(old[1])) == .bringHere(new[1]))
        #expect(board.withNewNames(.two(old[0], old[2])) == nil)
        #expect(board.withNewNames(.one(old[2])) == nil)
    }

    enum NoList: CaseIterable {
        case windowGone
        case blocked
        case noAnswer

        var problem: ClientWindowsState.Problem {
            switch self {
            case .windowGone: .windowGone
            case .blocked: .blocked(.sharingStopped)
            case .noAnswer: .arrangementNoAnswer
            }
        }
    }

    private func phoneWithAListOnItsWay(answerLimit: Duration = .seconds(5)) async throws -> FitPhone {
        let phone = try await FitPhone.start(windows: [11, 12], answerLimit: answerLimit)
        phone.store.loadWindows()
        try await phone.wait { phone.store.windows.board != nil }
        await phone.transport.answerWindows { _ in nil }
        phone.store.startFit(isPad: false)
        try await phone.wait { await phone.steps() == ["list", "list"] }
        return phone
    }
}

private extension FitPhone {
    func asksForTheOldList() async -> Bool {
        await transport.sentControlMessages.contains { message in
            if case .listWindows = message { true } else { false }
        }
    }

    func arrangedWindows() async -> [WindowIdentity] {
        await transport.sentControlMessages.flatMap { message -> [WindowIdentity] in
            guard case let .windows(.arrange(_, _, arrangement)) = message else { return [] }
            return arrangement.windows
        }
    }
}
