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
        #expect(phone.store.canAsk)
        await phone.store.disconnect(reason: "test complete")
    }
}

@MainActor
private extension AskPhone {
    func receiveReadiness(_ isOn: Bool) async throws {
        try await transport.enqueueControl(.askReadiness(isOn: isOn))
        try await waitForClientCondition { store.screenState.isAskOnMac == isOn }
    }
}
