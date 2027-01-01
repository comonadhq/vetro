import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroClient

struct TryCase: Sendable {
    let state: MacState
    let staysInList: Bool

    static let all: [Self] = [
        Self(state: .known(.asleep, battery: nil), staysInList: true),
        Self(state: .missed(.noAnswer), staysInList: true),
        Self(state: .missed(.noAnswerHere), staysInList: true),
        Self(state: .missed(.awayFromItsWiFi), staysInList: true),
        Self(state: .missed(.outOfReach), staysInList: true),
        Self(state: .known(.awake, battery: nil), staysInList: false),
        Self(state: .known(.locked, battery: nil), staysInList: false),
        Self(state: .checking, staysInList: false),
        Self(state: .missed(.needsSignIn), staysInList: false),
        Self(state: .missed(.refused), staysInList: false),
        Self(state: .missed(.noNetwork), staysInList: false)
    ]
}

@MainActor
@Suite("A tap on a Mac that sleeps keeps the list", .serialized, .timeLimit(.minutes(1)))
struct AsleepTryTests {
    @Test(
        "Only a Mac that gave no answer is tried in the list [control:asleep-try-in-list]",
        arguments: TryCase.all
    )
    func onlyASilentMacStaysInTheList(row: TryCase) async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        put(row.state, of: phone.studio, on: phone)
        #expect(row.state.isUnlikelyToAnswer == row.staysInList)

        try await holdTry(of: phone.studio, on: phone)

        #expect(store.pendingConnectAttempt?.hasPlan == true)
        #expect(store.pendingConnectAttempt?.staysInList == row.staysInList)
        #expect(!store.canConnect(to: phone.studio))
        #expect(store.canConnect(to: phone.laptop))
        await phone.stop()
    }

    @Test("With an open Session, the page of the connection shows [control:asleep-try-from-session]")
    func openSessionShowsThePage() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        try await store.connect(to: phone.laptop)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        put(.known(.asleep, battery: nil), of: phone.studio, on: phone)

        try await holdTry(of: phone.studio, on: phone)

        #expect(store.pendingConnectAttempt?.staysInList == false)
        await phone.stop()
    }

    @Test("During the try, a tap on another Mac opens that Mac [control:asleep-try-other-mac]")
    func otherMacReplacesTheTry() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        put(.known(.asleep, battery: nil), of: phone.studio, on: phone)
        try await holdTry(of: phone.studio, on: phone)
        #expect(store.noticesInCard(of: phone.studio) == [.connecting])

        store.openMac(phone.laptop)
        try await phone.wait("the other Mac") { store.isInSession(with: phone.laptop) }

        #expect(store.pendingConnectAttempt == nil)
        #expect(store.endedSession == nil)
        #expect(store.macState(of: phone.studio) == .known(.asleep, battery: nil))
        await phone.stop()
    }

    @Test("The row says Connecting with Cancel, and its end is in the same card [control:asleep-try-row]")
    func rowShowsTheTryAndItsEnd() async throws {
        let phone = try await SessionPhone.start()
        put(.known(.asleep, battery: nil), of: phone.studio, on: phone)
        let before = try await words(on: phone.store)
        #expect(before.contains("Tap to try"), "\(before)")
        try await holdTry(of: phone.studio, on: phone)
        let during = try await words(on: phone.store)
        for part in ["Studio Mac", "MacBook Pro", "Connecting", "Cancel"] {
            #expect(during.contains(part), "\(part) in \(during)")
        }
        #expect(!during.contains("Asleep"), "\(during)")
        await phone.stop()

        let harness = try await SessionEndHarness.make()
        let store = harness.store
        await harness.disconnect()
        store.wakeEntitlementStatusProvider = { .missing }
        let sleptAt = store.clock() - 600
        store.firstScreen.facts[harness.host.publicKeyHex] = MacFact(condition: .asleep, atUnixSeconds: sleptAt)
        try await harness.tapRow(failingWith: .requestTimedOut)

        #expect(store.noticesInCard(of: harness.host) == [.ended])
        #expect(store.firstScreen.facts[harness.host.publicKeyHex]?.atUnixSeconds == sleptAt)
        let after = try await words(on: store)
        for part in ["went to sleep", "Connect Again"] {
            #expect(after.contains(part), "\(part) in \(after)")
        }
    }

    @Test("A Mac that cannot answer shows no windows, and they return with it [control:mac-windows-hide]", arguments: [
        (MacState.known(.asleep, battery: nil), false),
        (.missed(.noAnswer), false),
        (.checking, true),
        (.missed(.needsSignIn), true),
        (.known(.awake, battery: nil), true)
    ])
    func windowsHideWithASilentMac(state: MacState, showsWindows: Bool) async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let window = try RecentWindow(phone.window(501, "Notes", app: "Notes", revision: 1))
        store.firstScreen.windows[phone.studio.publicKeyHex] = RecentWindows(
            all: [window],
            frontApp: nil,
            atUnixSeconds: phone.clock.now
        )

        put(state, of: phone.studio, on: phone)
        #expect(store.windowsInReach(of: phone.studio).isEmpty == !showsWindows)

        put(.known(.awake, battery: nil), of: phone.studio, on: phone)
        #expect(store.windowsInReach(of: phone.studio) == [window])
        store.firstScreen.refusals = [phone.studio.publicKeyHex]
        #expect(store.windowsInReach(of: phone.studio).isEmpty)
    }

    private func put(_ state: MacState, of mac: PairedHostRecord, on phone: SessionPhone) {
        let (store, key, now) = (phone.store, mac.publicKeyHex, phone.clock.now)
        store.firstScreen.now = now
        store.firstScreen.facts[key] = nil
        store.firstScreen.missedChecks[key] = nil
        switch state {
        case let .known(condition, _):
            store.firstScreen.facts[key] = MacFact(condition: condition, atUnixSeconds: now)
        case let .missed(reason):
            store.firstScreen.missedChecks[key] = .next(after: nil, reason: reason, at: now)
        case .checking:
            break
        }
    }

    private func holdTry(of mac: PairedHostRecord, on phone: SessionPhone) async throws {
        phone.shelf.holdNext()
        phone.store.openMac(mac)
        try await phone.wait("the held dial") { await phone.shelf.last?.hasVisitorAtGate == true }
    }

    private func words(on store: WorkspaceStore) async throws -> String {
        let page = WorkspaceRootView(store: store, isPadOverride: false, observesHardwareInput: false)
        return try await recognizeRenderedLines(in: page, style: .light).map(\.text).joined(separator: " ")
    }
}
