import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Only This Display on the Phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientOnlyThisDisplayTests {
    @Test("The switch and the search need the feature, and a tap needs the display [control:client-only-display-offer]")
    func switchShowsWhereItWorks() async throws {
        let older = try await phone(features: .v1Baseline.subtracting(.onlyThisDisplay))
        let current = try await phone()
        await current.store.setOnlyThisDisplay(isOn: true)
        #expect(current.store.block(of: .onlyThisDisplay) == .noVetroDisplay)
        #expect(await requests(current).isEmpty)
        try showVetroDisplay(on: older)
        try showVetroDisplay(on: current)

        await older.store.setOnlyThisDisplay(isOn: true)
        #expect(await requests(older).isEmpty)
        #expect(current.store.block(of: .onlyThisDisplay) == nil)
        #expect([older, current].map(\.store.offersOnlyThisDisplay) == [false, true])
        #expect([older, current].map { phone in
            FunctionResults(query: "only this display", macs: [], facts: phone.store.functionFacts).all.map(\.id)
        } == [[], ["onlyThisDisplay"]])
        await older.store.disconnect(reason: "test complete")
        await current.store.disconnect(reason: "test complete")
    }

    @Test("One tap sends one request, and the switch follows the Mac [control:client-only-display-switch]")
    func switchFollowsTheMac() async throws {
        let phone = try await phone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        try showVetroDisplay(on: phone)

        await phone.store.setOnlyThisDisplay(isOn: true)
        await phone.store.setOnlyThisDisplay(isOn: false)
        let sent = await requests(phone)
        let whileItWaits = (phone.store.isOnlyThisDisplayOn, phone.store.readyInputSurfaceRevision)
        try await answer(phone, to: sent[0].id, isOn: true, rejection: nil)
        let afterTheAnswer = phone.store.isOnlyThisDisplayOn
        try await phone.transport.enqueueInbound(.control(.onlyThisDisplayState(isOn: false)))
        try await waitForClientCondition { !phone.store.isOnlyThisDisplayOn }

        #expect(sent.map(\.isOn) == [true])
        #expect(whileItWaits.0)
        #expect(whileItWaits.1 == nil)
        #expect(afterTheAnswer)
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
    }

    @Test("A Mac that keeps its screens says so and gives the next step [control:client-only-display-refused]")
    func refusalGivesTheNextStep() async throws {
        let phone = try await phone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        try showVetroDisplay(on: phone)
        await phone.store.setOnlyThisDisplay(isOn: true)

        try await answer(phone, to: requests(phone)[0].id, isOn: false, rejection: .modeApplyRejected)

        #expect(!phone.store.isOnlyThisDisplayOn)
        #expect(phone.store.displayFocusState.surfaceNoticeBanner?.key == "Your Mac kept its own screens. Try again.")
    }

    @Test("View-Only still permits Off, and a new Session starts off [control:client-only-display-off]")
    func offWorksInViewOnly() async throws {
        let phone = try await phone()
        try showVetroDisplay(on: phone)
        try await phone.transport.enqueueInbound(.control(.onlyThisDisplayState(isOn: true)))
        try await phone.transport.enqueueInbound(.control(.setInputEnabled(false)))
        try await waitForClientCondition { !phone.store.isEffectiveInputEnabled && phone.store.isOnlyThisDisplayOn }

        await phone.store.setOnlyThisDisplay(isOn: false)
        #expect(await requests(phone).map(\.isOn) == [false])
        await phone.store.disconnect(reason: "test complete")
        #expect(!phone.store.isOnlyThisDisplayOn)
    }

    private func phone(features: ProtocolFeatureSet = .v1Baseline) async throws -> DisplayFocusClientFixture {
        try await makeDisplayFocusClientFixture(features: features)
    }

    private func showVetroDisplay(on phone: DisplayFocusClientFixture, revision: UInt64 = 2) throws {
        try phone.store.applySurfaceChanged(SurfaceOutcome(
            requestID: nil,
            surfaceRevision: revision,
            surface: .display(vetroDisplay())
        ))
    }

    private func vetroDisplay() throws -> DisplaySurfaceInfo {
        try DisplaySurfaceInfo(
            displayID: 77,
            isVirtual: true,
            aspect: .viewport,
            width: 600,
            height: 1300,
            scaleFactor: 2
        )
    }

    private func answer(
        _ phone: DisplayFocusClientFixture,
        to id: UUID,
        isOn: Bool,
        rejection: SurfaceRejectionReason?
    ) async throws {
        try await phone.transport.enqueueInbound(.control(.onlyThisDisplayState(isOn: isOn)))
        try await phone.transport.enqueueInbound(.control(.surfaceChanged(SurfaceOutcome(
            requestID: id,
            surfaceRevision: 3,
            surface: .display(vetroDisplay()),
            rejection: rejection
        ))))
        try await waitForClientCondition { phone.store.displayFocusState.pendingRequestID == nil }
    }

    private func requests(_ phone: DisplayFocusClientFixture) async -> [(id: UUID, isOn: Bool)] {
        await phone.transport.sentControlMessages.compactMap { message in
            if case let .setOnlyThisDisplay(id, isOn) = message { (id, isOn) } else { nil }
        }
    }
}
