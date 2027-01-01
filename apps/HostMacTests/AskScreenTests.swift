import AskEngine
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Testing
@testable import VetroHost

extension DesktopAskTests {
    private enum Answer {
        case works
        case refusal
        case failure
    }

    private enum Take {
        case list
        case picture
    }

    @concurrent
    private static func look(
        _ take: Take,
        _ answer: Answer,
        after gate: HostTestPauseGate? = nil
    ) async throws(AskScreenProblem) {
        let work: @Sendable () async throws -> sending Void = {
            await gate?.pauseOnce()
            switch answer {
            case .works: return
            case .refusal: throw NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
            case .failure: throw CocoaError(.fileNoSuchFile)
            }
        }
        switch take {
        case .list: try await AskScreen.list(work)
        case .picture: try await AskScreen.picture(work)
        }
    }

    private func withAskScreen(
        of mac: HostSessionController,
        _ body: () async throws -> Void
    ) async rethrows {
        let before = AskScreen.owner.mac
        AskScreen.owner.mac = mac
        defer { AskScreen.owner.mac = before }
        try await body()
    }

    @Test("Only a picture of Ask is a proof, and the list of windows is none [control:host-ask-proof]")
    func onlyAPictureIsAProof() async throws {
        let mac = try makeMac()
        for access in [HostScreenAccess.refused, .switchOn] {
            mac.sharing.screen = access
            try await withAskScreen(of: mac) {
                try await Self.look(.list, .works)
                #expect(mac.sharing.screen == access)
                try await Self.look(.picture, .works)
                #expect(mac.sharing.screen.proof != nil)
            }
        }
    }

    @Test("Ask names a refusal of macOS [control:host-ask-screen]")
    func askNamesTheRefusal() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.readScreenSwitch()
        await withAskScreen(of: mac) {
            await #expect(throws: AskScreenProblem.failed) {
                try await Self.look(.picture, .failure)
            }
            #expect(mac.askScreenLine == nil)
            await #expect(throws: AskScreenProblem.refused) {
                try await Self.look(.picture, .refusal)
            }
        }
        #expect(mac.sharing.screen == .refused)
        #expect(mac.askScreenLine?.contains("got no Allow") == true)
    }

    @Test("Ask names the open question while its picture waits, and not after it [control:host-ask-question]")
    func askNamesTheOpenQuestion() async throws {
        let mac = try makeMac()
        let gate = HostTestPauseGate()
        mac.turnAsk(true)
        mac.readScreenSwitch()
        mac.macPromptFinder = ScriptedPrompts(first: nil, later: .aboutTheScreen)
        mac.sharing.screenServices.questionTime = .milliseconds(5)
        try await withAskScreen(of: mac) {
            let picture = Task { try? await Self.look(.picture, .failure, after: gate) }
            await gate.waitUntilPaused()
            try await waitUntilMain { mac.sharing.screen.isAsking }
            #expect(mac.askScreenLine?.contains("choose Allow") == true)
            await gate.release()
            _ = await picture.value
        }
        #expect(mac.sharing.screen == .switchOn)
        #expect(mac.askScreenLine == nil)
    }
}
