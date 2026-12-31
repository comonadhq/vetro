import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("Voice commands for an installed Mac app", .serialized, .timeLimit(.minutes(1)))
struct CompanionTests {
    @Test("Only the matching reply opens the shortcut [control:client-companion-open]")
    func open() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let key = ShortcutKeyStroke(scancode: 49, modifiers: [.control, .option])
        store.openMenuSearch()
        store.openCompanion(then: key)
        let id = try #require(store.companion.pending)
        try await waitForClientCondition { await requests(phone).count == 1 }
        store.receiveCompanion(.opened, id: UUID())
        #expect(store.companion.pending == id)
        try await phone.transport.enqueueInbound(.control(.device(.companionResult(id: id, .opened))))
        try await waitForClientCondition { await requests(phone).count == 2 }
        let next = try #require(store.companion.pending)
        #expect(id != next)
        #expect(await requests(phone) == [
            .companion(id: id, revision: 1, .open),
            .companion(id: next, revision: 1, .shortcut(key))
        ])
        store.receiveCompanion(.shortcutSent, id: next)
        #expect(store.companion.result == .shortcutSent)
        store.openCompanion(then: key)
        let late = try #require(store.companion.pending)
        store.closeMenuSearch()
        store.receiveCompanion(.opened, id: late)
        #expect(store.companion.pending == nil)
        #expect(store.companion.result == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("Voice stays on the phone until insertion into the selected field [control:client-companion-voice]")
    func voice() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        store.openMenuSearch()
        try store.handleIncomingFrontmostApp(FrontmostAppBundleID(CompanionCommand.applicationID))
        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, cursor: nil))
        #expect(store.companionField == 7)
        let page = CompanionSheet(store: store, onBack: {})
        let text = try await recognizeRenderedLines(in: page, style: .light).map(\.text).joined(separator: " ")
        #expect(text.contains("Dictate to a Mac App") && text.contains("Type It on the Mac"), "\(text)")
        #expect(text.contains("Vetro is not made by OpenAI."), "\(text)")
        let draft = AskDraft()
        let backend = FakeDictationBackend()
        draft.start(with: backend, locale: .current) { store.companionField == 7 }
        try await waitForClientCondition { backend.latestSession != nil }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Show my calendar"))
        try await waitForClientCondition { !draft.text.isEmpty }
        await draft.stop()
        #expect(await requests(phone).isEmpty)
        store.insertCompanionDraft(draft.text, field: 6)
        store.insertCompanionDraft("Do this\n", field: 7)
        #expect(store.companion.pending == nil)
        store.insertCompanionDraft(draft.text, field: 7)
        let id = try #require(store.companion.pending)
        try await waitForClientCondition { await requests(phone).count == 1 }
        let words = try AskText("Show my calendar")
        #expect(await requests(phone) == [.companion(id: id, revision: 1, .insert(field: 7, words))])
        store.receiveCompanion(.inserted, id: id)
        store.handleIncomingFrontmostApp(nil)
        #expect(store.companionField == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("Only another field, Session or lock clears the words [control:voice-words-companion]")
    func wordsStayWithTheirField() {
        let words = CompanionWords()
        let session = UUID()
        func context(_ session: UUID, revision: UInt64 = 1, lock: UInt64 = 0) -> AskContext {
            AskContext(session: session, revision: revision, lock: lock, blocks: 0)
        }
        func write() {
            words.contextChanged(to: context(session))
            words.fieldChanged(to: 7)
            words.draft.text = "Show my calendar"
        }
        write()
        words.fieldChanged(to: nil)
        words.fieldChanged(to: 7)
        words.contextChanged(to: context(session, revision: 2))
        #expect(words.draft.text == "Show my calendar")
        words.fieldChanged(to: 8)
        #expect(words.draft.text.isEmpty)
        write()
        words.contextChanged(to: context(UUID()))
        #expect(words.draft.text.isEmpty)
        write()
        words.contextChanged(to: context(session, lock: 1))
        #expect(words.draft.text.isEmpty)
    }

    @Test("An inactive moment keeps the field of the app and its words [control:voice-question-companion]")
    func inactiveMomentKeepsTheField() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        try store.handleIncomingFrontmostApp(FrontmostAppBundleID(CompanionCommand.applicationID))
        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, cursor: nil))
        await store.handleScenePhaseChange(.inactive)
        #expect(store.companionField == 7)
        #expect(!store.canUseCompanion)
        await store.disconnect(reason: "test complete")
        #expect(store.companionField == nil)
    }

    @Test("A block, a failed launch or an older Mac prevents a shortcut [control:client-companion-block]")
    func blocked() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let key = store.companionShortcut
        store.openCompanion(then: key)
        let id = try #require(store.companion.pending)
        store.receiveCompanion(.notInstalled, id: id)
        #expect(store.companion.pending == nil && store.companion.result == .notInstalled)
        store.openCompanion(then: key)
        let later = try #require(store.companion.pending)
        store.handleIncomingInputBlock(.passwordField)
        store.handleIncomingInputBlock(nil)
        store.receiveCompanion(.opened, id: later)
        #expect(store.companion.pending == nil)
        await store.disconnect(reason: "test complete")
        let old = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.companion))
        #expect(!old.store.canUseCompanion)
        await old.store.disconnect(reason: "test complete")
    }

    private func requests(_ phone: DisplayFocusClientFixture) async -> [DeviceMessage] {
        await phone.transport.sentControlMessages.compactMap { message in
            if case let .device(device) = message, case .companion = device { device } else { nil }
        }
    }
}
