import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@Suite("Leave the Field", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientLeaveFieldTests {
    private let place = MessagePlace.workspace(isCovered: false, showsGuide: false)

    @Test("Only a password field of an app on an open Mac has the button [control:client-leave-offered]")
    func onlyAFieldOfAnAppHasTheButton() async throws {
        let phone = try await FieldPhone.start()
        #expect(phone.store.canLeaveField)
        phone.store.handleIncomingMacPrompt(.password)
        #expect(!phone.store.canLeaveField)
        phone.store.handleIncomingMacPrompt(nil)
        #expect(phone.store.canLeaveField)
        for reason in InputBlockReason.allCases {
            phone.store.handleIncomingInputBlock(reason)
            #expect(phone.store.canLeaveField == (reason == .passwordField), "\(reason)")
        }
        phone.store.handleIncomingInputBlock(nil)
        #expect(!phone.store.canLeaveField)
        await phone.store.disconnect(reason: "test complete")

        let older = try await FieldPhone.start(features: .v1Baseline.subtracting(.leaveField))
        #expect(!older.store.canLeaveField)
        await older.store.leaveField()
        #expect(await older.requests().isEmpty)
        await older.store.disconnect(reason: "test complete")
    }

    @Test("One tap sends one request, and a tap in the first moment sends none [control:client-leave-once]")
    func oneTapSendsOneRequest() async throws {
        let phone = try await FieldPhone.start(isRested: false)
        await phone.store.leaveField()
        #expect(await phone.requests().isEmpty)

        phone.store.screenState.fieldLeave.rest = TapRest()
        await phone.store.leaveField()
        await phone.store.leaveField()
        #expect(phone.store.isLeavingField)
        #expect(phone.store.messagesThatEnd(in: place).isEmpty)
        #expect(await phone.requests() == [1])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A field that stays open says so, and the person can try again [control:client-leave-still-open]")
    func openFieldSaysSo() async throws {
        let phone = try await FieldPhone.start()
        let store = phone.store
        _ = store.takeWords(in: place)
        for number in 1 ... 2 as ClosedRange<UInt32> {
            await store.leaveField()
            store.dismissInputBlockNotice()
            store.handleIncomingLeaveField(.ended(number: number + 7, .stillOpen))
            #expect(store.isLeavingField)
            store.handleIncomingLeaveField(.ended(number: number, .stillOpen))
            #expect(!store.isLeavingField)
            #expect(store.shownKinds == [.passwordField])
            let words = try #require(store.takeWords(in: place))
            #expect(words.contains("The field is still open.") && words.contains("Finish it on the Mac."), "\(words)")
            store.screenState.fieldLeave.rest = TapRest()
        }
        #expect(await phone.requests() == [1, 2])
        store.handleIncomingInputBlock(nil)
        store.handleIncomingInputBlock(.passwordField)
        #expect(store.fieldNotice.title.key == "A password field is open on the Mac.")

        await store.leaveField()
        store.handleIncomingInputBlock(nil)
        store.handleIncomingLeaveField(.ended(number: 3, .stillOpen))
        store.handleIncomingInputBlock(.passwordField)
        #expect(store.fieldNotice.title.key == "A password field is open on the Mac.")
        await store.disconnect(reason: "test complete")
    }

    @Test("VoiceOver speaks each result one time, and nothing before the answer [control:client-leave-voice]")
    func eachResultIsSpokenAfterTheAnswer() async throws {
        let phone = try await FieldPhone.start()
        let store = phone.store
        _ = store.takeWords(in: place)
        for number in 1 ... 2 as ClosedRange<UInt32> {
            store.screenState.fieldLeave.rest = TapRest()
            await store.leaveField()
            #expect(store.isLeavingField)
            #expect(store.takeWords(in: place) == nil)
            store.handleIncomingLeaveField(.ended(number: number, .stillOpen))
            #expect(store.takeWords(in: place) == "The field is still open. Finish it on the Mac.")
            #expect(store.takeWords(in: place) == nil)
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("After the field, a message says that the Mac takes input again [control:client-leave-done]")
    func leftFieldSaysSo() async throws {
        let phone = try await FieldPhone.start()
        let store = phone.store
        _ = store.takeWords(in: place)
        await store.leaveField()
        try await ClientCareTestSupport.enqueueControl(.inputBlock(nil), on: phone.transport)
        try await ClientCareTestSupport.enqueueControl(.leaveField(.ended(number: 1, .left)), on: phone.transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.screenState.fieldLeave.hasLeft }

        #expect(store.shownKinds == [.passwordField])
        #expect(store.takeWords(in: place) == "Vetro left the field. You can use the Mac again.")
        store.endMessages(store.messagesThatEnd(in: place))
        #expect(store.shownKinds.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A Mac that refuses says nothing more than its state [control:client-leave-refused]",
        arguments: [InputBlockReason.passwordField, .screenLocked]
    )
    func refusalKeepsTheState(reason: InputBlockReason) async throws {
        let phone = try await FieldPhone.start()
        await phone.store.leaveField()
        phone.store.handleIncomingInputBlock(reason)
        phone.store.handleIncomingLeaveField(.ended(number: 1, .notAllowedNow))
        #expect(!phone.store.isLeavingField)
        let isOpen = reason == .passwordField
        #expect(phone.store.shownKinds == (isOpen ? [.passwordField] : []))
        #expect(phone.store.blockedPanel?.reason == (isOpen ? nil : reason))
        #expect(!phone.store.screenState.fieldLeave.isStillOpen && !phone.store.screenState.fieldLeave.hasLeft)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "The message shows its text and its button at each text size [control:client-leave-text-sizes]",
        arguments: [DynamicTypeSize.large, .accessibility1, .accessibility5]
    )
    func messageShowsItsButton(size: DynamicTypeSize) async throws {
        let phone = try await FieldPhone.start()
        let reason = try #require(phone.store.visibleInputBlock)
        let banner = InputBlockBannerView(store: phone.store, notice: phone.store.blockNotice(for: reason))
        let lines = try await recognizeRenderedLines(
            in: banner.environment(\.dynamicTypeSize, size),
            size: CGSize(width: 402, height: 874),
            style: .light
        )
        let text = lines.map(\.text).joined(separator: " ")
        for part in ["password", "Finish", "outside", "Leave", "Field"] {
            #expect(text.contains(part), "\(part): \(text)")
        }
        await phone.store.disconnect(reason: "test complete")
    }
}

@MainActor
private struct FieldPhone {
    let store: WorkspaceStore
    let transport: RecordingCareControlTransport

    static func start(features: ProtocolFeatureSet = .v1Baseline, isRested: Bool = true) async throws -> FieldPhone {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore(features: features)
        try await ClientCareTestSupport.enqueueControl(.inputBlock(.passwordField), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .passwordField }
        store.showInputBlockNotice()
        if isRested {
            store.screenState.fieldLeave.rest = TapRest()
        }
        return FieldPhone(store: store, transport: transport)
    }

    func requests() async -> [UInt32] {
        await ClientCareTestSupport.sentControlMessages(on: transport).compactMap {
            if case let .leaveField(.leave(number)) = $0 { number } else { nil }
        }
    }
}
