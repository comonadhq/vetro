import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test("Ask that is off on the Mac asks for no Face ID and sends nothing [control:client-ask-off]")
    func askThatIsOffSendsNothing() async throws {
        let phone = try await askPhone()
        #expect(phone.store.canAsk)
        #expect(phone.store.askOffLine == nil)

        try await phone.receiveReadiness(false)
        #expect(!phone.store.canAsk)
        phone.store.startAsk("press Save")
        #expect(phone.store.ask.problem?.key == "Off on %@. Turn it on there in Vetro, Settings, Ask.")
        #expect(phone.checkCount == 0)
        #expect(await phone.requests().isEmpty)

        try await phone.receiveReadiness(true)
        #expect(phone.store.canAsk)
        #expect(phone.store.askOffLine == nil)
        _ = try await phone.start("press Save")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Ask that goes off during the check says so and sends nothing [control:client-ask-off-check]")
    func askGoesOffDuringTheCheck() async throws {
        let phone = try await askPhone()
        phone.store.setMacActionBiometricPolicy(.everyAction)
        phone.store.startAsk("press Save")
        try await waitForClientCondition { phone.store.ask.isCheckingPerson }
        try await phone.receiveReadiness(false)
        try await phone.finishCheck(.authenticated)
        #expect(phone.store.ask.problem?.key == "Off on %@. Turn it on there in Vetro, Settings, Ask.")
        #expect(await phone.requests().isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Ask that goes off between two steps says so and forgets the later step [control:client-ask-off-plan]")
    func askGoesOffBetweenTwoSteps() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("turn on Grid then Search")
        try await phone.receive(id, .ended(.alreadySet))
        #expect(phone.store.ask.nextStep?.value == "Search")
        try await phone.receiveReadiness(false)
        #expect(phone.store.ask.nextStep == nil)
        #expect(phone.store.ask.problem?.key == "Off on %@. Turn it on there in Vetro, Settings, Ask.")
        #expect(phone.store.visibleAsk != nil)
        try await phone.receiveReadiness(true)
        #expect(phone.store.ask.nextStep == nil && !phone.store.hasOpenAskWork)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("The next Mac starts with no Ask state of the last one [control:client-ask-off-next-mac]")
    func nextMacStartsWithNoState() async throws {
        let phone = try await askPhone()
        try await phone.receiveReadiness(false)
        phone.store.resetMacHandoff()
        #expect(phone.store.askOffLine == nil)
        #expect(phone.store.askAccess == .waitsForTheMac)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Before the Mac says that Ask is on, the phone asks for no Face ID [control:client-ask-wait]")
    func askWaitsForTheAnswerOfTheMac() async throws {
        let phone = try await askPhone(macTellsIfAskIsOn: false)
        phone.store.setMacActionBiometricPolicy(.everyAction)
        #expect(phone.store.askAccess == .waitsForTheMac && !phone.store.canAsk)
        #expect(phone.store.askOffLine == nil)
        phone.store.startAsk("press Save")
        #expect(phone.store.ask.problem?.key == "Ask did not start, because the Mac was not ready. Try again.")
        #expect(phone.store.ask.checkTask == nil && phone.checkCount == 0)
        #expect(await phone.requests().isEmpty)

        phone.store.handleIncomingInputBlock(.screenLocked)
        #expect(phone.store.askAccess == .closed)
        phone.store.handleIncomingInputBlock(nil)
        try await phone.receiveReadiness(true)
        #expect(phone.store.canAsk)
        _ = try await phone.start("press Save")
        #expect(phone.checkCount == 1)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("An older Mac that never tells its Ask state keeps Ask open [control:client-ask-older-mac]")
    func olderMacKeepsAskOpen() async throws {
        let phone = try await askPhone(macTellsIfAskIsOn: false)
        phone.store.sessionStateMachine = try FixtureSession.agreed(
            features: .v1Baseline.subtracting(.askReadiness)
        )
        #expect(phone.store.screenState.isAskOnMac == nil)
        #expect(phone.store.canAsk)
        await phone.store.disconnect(reason: "test complete")
    }
}
