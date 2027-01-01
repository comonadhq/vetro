import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
@Suite("An iPhone stops lending when it may not go on")
struct LentMicrophoneLimitTests {
    @Test("A tap that reaches the background starts no Tailscale node [control:lend-tailscale-away]")
    func lateTapStartsNoNode() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let phone = try await SessionPhone.start(
            doubles: SessionPhoneDoubles(clientTailnet: makeTestClientTailnet(driver: driver))
        )
        let store = phone.store
        _ = try store.identityStore.loadOrCreateStaticKey()
        store.isRemoteAccessOn = true
        store.tailnetSettings.setHasStoredSignIn(true)
        await store.enqueueTailnetPolicy(presence: .background).value
        let away = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: phone.studio.publicKeyHex,
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        guard case .refused(.noAnswer) = await store.openWordLine(to: away) else {
            Issue.record("A phone in the background opened a line")
            return
        }
        #expect(await !driver.calls.contains(.start))
        #expect(store.tailnetCommand == .stop)
        await phone.stop()
    }

    enum Stage: CaseIterable {
        case dialing, askIsOff, listening
    }

    @Test(
        "The end of the plan ends each stage of a lend with no more words [control:lend-plan-end]",
        arguments: Stage.allCases
    )
    func endOfThePlanEndsTheLend(stage: Stage) async throws {
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let phone = try await LendingPhone.start(hasPlan: false, billing: billing)
        let words = try HeardWords(sentence: 1, text: "Open", isFinal: false)
        switch stage {
        case .dialing:
            phone.microphone.openLine = { [line = phone.line] _, _ in
                line.note("dial")
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) }
                return .open(line.line)
            }
            phone.lend()
            try await phone.phone.wait("the dial") { phone.line.log == ["dial"] }
        case .askIsOff:
            phone.lend()
            try phone.line.show(.askIsOff)
            try await phone.wait(for: .askIsOff)
        case .listening:
            try await phone.listen()
            try phone.ear.hear(words.text)
            try await phone.phone.wait("the words") { phone.microphone.words == words.text }
            try phone.ear.holdLastWords(HeardWords(sentence: 1, text: "Open Notes", isFinal: true))
        }
        billing.setVerifiedProductIDs([])
        await phone.store.refreshEntitlement()
        try phone.ear.hear("Open Notes")
        #expect(phone.microphone.phase == .off)
        #expect(!phone.microphone.isRunning)
        #expect(phone.store.isPlanPagePresented)
        try await phone.waitForTheEnd()
        let sent: [PhoneWords] = switch stage {
        case .dialing: []
        case .askIsOff: [.prepares, .closed(.left)]
        case .listening: [.prepares, .listens, .hears(words), .closed(.left)]
        }
        #expect(phone.line.sent == sent)
        await phone.phone.stop()
    }

    @Test("When the plan ends just after Stop, no last words leave [control:lend-plan-stop]")
    func endOfThePlanOverrulesAStop() async throws {
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let phone = try await LendingPhone.start(hasPlan: false, billing: billing)
        try await phone.listen()
        phone.ear.holdFinish()
        try phone.ear.holdLastWords(HeardWords(sentence: 1, text: "Open Notes", isFinal: true))
        phone.microphone.stop()
        try await phone.phone.wait("the last words") { phone.ear.isFinishing }
        billing.setVerifiedProductIDs([])
        await phone.store.refreshEntitlement()
        phone.ear.releaseFinish()
        try await phone.waitForTheEnd()
        #expect(phone.line.sent == [.prepares, .listens, .closed(.left)])
        await phone.phone.stop()
    }

    @Test("When the plan ends during the goodbye of a lost microphone, no last words leave [control:lend-plan-lost]")
    func endOfThePlanOverrulesALostMicrophone() async throws {
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let phone = try await LendingPhone.start(hasPlan: false, billing: billing)
        try await phone.listen()
        phone.line.holdGoodbye()
        phone.ear.lose(.microphoneTaken)
        try await phone.phone.wait("the goodbye") { phone.line.goodbye == .closed(.noMicrophone) }
        billing.setVerifiedProductIDs([])
        await phone.store.refreshEntitlement()
        try await phone.phone.wait("the goodbye with no words") { phone.line.goodbye == .closed(.left) }
        phone.line.releaseGoodbye()
        try await phone.waitForTheEnd()
        #expect(phone.line.sent == [.prepares, .listens, .closed(.left)])
        await phone.phone.stop()
    }

    @Test("The ear hears if the Mac dropped the words or cut them [control:lend-drop]")
    func dropIsNoCut() async throws {
        let phone = try await LendingPhone.start()
        try await phone.listen()
        try phone.ear.hear("Open Notes")
        try await phone.phone.wait("the words") { phone.microphone.words == "Open Notes" }
        try phone.line.show(.listening, sentence: 2, dropsBefore: 2)
        try await phone.phone.wait("the drop") { phone.ear.drops == [2] }
        #expect(phone.ear.cuts.isEmpty && phone.microphone.words.isEmpty)
        try phone.line.show(.working, sentence: 3, dropsBefore: 2)
        try await phone.phone.wait("the cut") { phone.ear.cuts == [3] }
        #expect(phone.ear.drops == [2])
        phone.microphone.stop()
        try await phone.waitForTheEnd()
        await phone.phone.stop()
    }
}
