import Foundation
import SwiftUI

enum AskScreenProblem: Error {
    case refused
    case failed
}

enum AskScreen {
    @MainActor
    final class Owner {
        weak var mac: HostSessionController?
    }

    @MainActor static let owner = Owner()

    static func list<Value>(
        _ take: () async throws -> sending Value
    ) async throws(AskScreenProblem) -> sending Value {
        try await look(isPicture: false, take)
    }

    static func picture<Value>(
        _ take: () async throws -> sending Value
    ) async throws(AskScreenProblem) -> sending Value {
        try await look(isPicture: true, take)
    }

    private static func look<Value>(
        isPicture: Bool,
        _ take: () async throws -> sending Value
    ) async throws(AskScreenProblem) -> sending Value {
        let question = await owner.mac?.watchForTheScreenQuestion()
        do {
            let value = try await take()
            question?.cancel()
            await owner.mac?.noteAskLook(.worked, isPicture: isPicture)
            return value
        } catch {
            question?.cancel()
            let result = ScreenAccessCheck.result(of: error)
            await owner.mac?.noteAskLook(result, isPicture: isPicture)
            throw result == .refused ? .refused : .failed
        }
    }
}

extension HostSessionController {
    func noteAskLook(_ result: ScreenCheckResult, isPicture: Bool) {
        switch result {
        case .worked where isPicture:
            noteScreenWorked()
            Task { await showThePictureInTheSession() }
        case .refused: noteScreenRefused()
        case .worked, .failed: noteScreen(.captureEnded)
        }
    }

    var askScreenLine: String? {
        switch sharing.screen {
        case .asking:
            "This Mac shows a question. If it asks about Vetro and the screen, choose Allow. Then ask again."
        case .refused:
            "macOS asked about the screen and got no Allow, so Vetro sees no picture."
        case .notChecked, .switchOff, .switchOn, .works:
            nil
        }
    }

    var askNoPictureLine: String {
        if let askScreenLine {
            return askScreenLine
        }
        return switch sharing.screen {
        case .works: "Vetro can see the screen now. Ask again."
        case .switchOff: "Allow Vetro for Mac in \(HostFunction.screenRecording.title). Then ask again."
        case .notChecked, .switchOn, .asking, .refused: DesktopTalk.Notice.noPicture.text
        }
    }
}

struct AskScreenNotice: View {
    let mac: HostSessionController
    let line: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(line, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            if mac.sharing.screen == .refused {
                Button(HostConnectStep.askForScreenAgain.title) { Task { await mac.checkScreen() } }
                    .buttonStyle(.kit())
                    .disabled(mac.sharing.screenCheck == .running)
            }
        }
        .accessibilityIdentifier("desktopAsk.screen")
    }
}

struct AskQuestionNotice: View {
    let mac: HostSessionController

    var body: some View {
        if mac.sharing.screen.isAsking, let line = mac.askScreenLine {
            AskScreenNotice(mac: mac, line: line)
        }
    }
}
