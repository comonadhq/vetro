import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@Suite("Black Screens on the Phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientBlackScreensTests {
    private static let isBack: LocalizedStringResource = """
    The screens of this Mac show the picture again. Turn on Black Screens in Windows to hide it.
    """

    @Test("The switch, the search and a request need the offer of the Mac [control:client-black-offer]")
    func functionNeedsTheOffer() async throws {
        let older = try await phone(features: .v1Baseline.subtracting(.blackScreens))
        let current = try await phone()

        await older.store.setBlackScreens(isOn: true)

        #expect(await requests(older).isEmpty)
        #expect([older, current].map(\.store.offersBlackScreens) == [false, true])
        #expect([older, current].map { phone in
            FunctionResults(query: "black screens", macs: [], facts: phone.store.functionFacts).all.map(\.id)
        } == [[], ["blackScreens"]])
        await older.store.disconnect(reason: "test complete")
        await current.store.disconnect(reason: "test complete")
    }

    @Test("One tap sends one request, and the line and the switch follow the Mac [control:client-black-switch]")
    func switchFollowsTheMac() async throws {
        let phone = try await phone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        await phone.store.setBlackScreens(isOn: true)
        await phone.store.setBlackScreens(isOn: true)
        let whileItWaits = [phone.store.isBlackScreensOn, phone.store.areMacScreensBlack]
        try await receive(.state(isOn: true), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.areMacScreensBlack }
        await phone.store.showPictureOfTheMacAgain()
        try await receive(.state(isOn: false), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { !phone.store.areMacScreensBlack }

        #expect(whileItWaits == [true, false])
        #expect(await requests(phone).map(\.isOn) == [true, false])
        #expect(!phone.store.isBlackScreensOn)
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)
    }

    @Test("When a person at the Mac takes the picture back, the phone says so [control:client-black-person]")
    func personAtTheMacEndsIt() async throws {
        let phone = try await phone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        try await receive(.state(isOn: true), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.areMacScreensBlack }
        #expect(phone.store.displayFocusState.surfaceNoticeBanner == nil)

        try await receive(.state(isOn: false), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { !phone.store.isBlackScreensOn }

        #expect(phone.store.displayFocusState.surfaceNoticeBanner?.key == Self.isBack.key)
    }

    @Test(
        "A refusal turns the switch off and gives its reason [control:client-black-refused]",
        arguments: BlackScreensRefusal.allCases
    )
    func refusalGivesItsReason(reason: BlackScreensRefusal) async throws {
        let phone = try await phone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        await phone.store.setBlackScreens(isOn: true)

        try await receive(.refused(requestID: requests(phone)[0].id, reason), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { !phone.store.isBlackScreensOn }

        #expect(phone.store.displayFocusState.surfaceNoticeBanner.map { String(localized: $0) }
            == String(localized: reason.text))
        #expect(Set(BlackScreensRefusal.allCases.map { String(localized: $0.text) }).count == 4)
    }

    @Test("A Session that cannot start with black screens says so [control:client-black-no-start]")
    func refusalWithNoTapShowsToo() async throws {
        let phone = try await phone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        try await receive(.refused(requestID: UUID(), .screensStillShow), on: phone)

        try await waitForClientCondition(timeout: .seconds(20)) {
            phone.store.displayFocusState.surfaceNoticeBanner?.key == BlackScreensRefusal.screensStillShow.text.key
        }
    }

    @Test("With no answer, the switch goes back and gives the next step [control:client-black-no-answer]")
    func noAnswerGivesTheNextStep() async throws {
        let phone = try await makeDisplayFocusClientFixture(surfaceRequestTimeout: .milliseconds(20))
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        await phone.store.setBlackScreens(isOn: true)
        try await waitForClientCondition(timeout: .seconds(20)) {
            phone.store.deviceDisplay.blackScreens.request == nil
        }

        #expect(!phone.store.isBlackScreensOn)
        #expect(phone.store.displayFocusState.surfaceNoticeBanner?.key
            == "The Mac did not get the request. Try again.")
    }

    @Test("View-Only sends nothing, and a new Session starts off [control:client-black-view-only]")
    func viewOnlySendsNothing() async throws {
        let phone = try await makeDisplayFocusClientFixture(inputEnabled: false)
        await phone.store.setBlackScreens(isOn: true)
        #expect(await requests(phone).isEmpty)
        #expect(phone.store.block(of: .blackScreens) == .macRefuses(.viewOnly, lockedMac: phone.store.lockedMacStep))

        try await receive(.state(isOn: true), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.areMacScreensBlack }
        #expect(phone.store.block(of: .blackScreens) == nil)
        await phone.store.disconnect(reason: "test complete")
        #expect(!phone.store.areMacScreensBlack)
    }

    @Test("This Mac shows one line and Show Picture only while the screens are black [control:client-black-line]")
    func thisMacShowsOneLine() async throws {
        let phone = try await phone()
        let before = try await text(of: phone)
        try await receive(.state(isOn: true), on: phone)
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.areMacScreensBlack }
        let during = try await text(of: phone)

        #expect(!before.contains("Show Picture"), "\(before)")
        #expect(during.contains("screens of this Mac"), "\(during)")
        #expect(during.contains("Show Picture"), "\(during)")
        await phone.store.disconnect(reason: "test complete")
    }

    private func text(of phone: DisplayFocusClientFixture) async throws -> String {
        let panel = MacPanelView(
            store: phone.store,
            hostName: "Studio Mac",
            actions: MacPanelActions(openFileImporter: {}, openMacDetails: nil, openSettings: {})
        ) { $0() }
        return try await recognizeRenderedLines(in: panel, style: .light).map(\.text).joined(separator: " ")
    }

    private func phone(features: ProtocolFeatureSet = .v1Baseline) async throws -> DisplayFocusClientFixture {
        try await makeDisplayFocusClientFixture(surfaceRequestTimeout: .seconds(60), features: features)
    }

    private func receive(_ message: BlackScreensMessage, on phone: DisplayFocusClientFixture) async throws {
        try await phone.transport.enqueueInbound(.control(.blackScreens(message)))
    }

    private func requests(_ phone: DisplayFocusClientFixture) async -> [(id: UUID, isOn: Bool)] {
        await phone.transport.sentControlMessages.compactMap { message in
            if case let .blackScreens(.set(id, isOn)) = message { (id, isOn) } else { nil }
        }
    }
}
