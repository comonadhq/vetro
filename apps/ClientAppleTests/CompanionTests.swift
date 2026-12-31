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

    @Test("Allow starts the microphone of this page only in an active Vetro [control:voice-question-companion]")
    func allowStartsThePage() async throws {
        for goesAway in [false, true] {
            let backend = FakeDictationBackend()
            let (store, words) = try await listeningPage(backend) { backend in
                backend.holdMicrophoneQuestion()
            }
            try await waitForClientCondition(label: "the question") { backend.isMicrophoneQuestionShown }
            await store.handleScenePhaseChange(.inactive)
            #expect(words.canListen(on: store))
            if goesAway { await store.handleScenePhaseChange(.background) }
            backend.answerMicrophoneQuestion(.granted)
            try await Task.sleep(for: .milliseconds(60))
            #expect(backend.openedMicrophoneCount == 0)
            await store.handleScenePhaseChange(.active)
            if goesAway {
                try await Task.sleep(for: .milliseconds(60))
            } else {
                try await waitForClientCondition(label: "the microphone") { words.draft.phase == .listening }
            }
            #expect(backend.openedMicrophoneCount == (goesAway ? 0 : 1))
            await store.disconnect(reason: "test complete")
        }
    }

    @Test("An inactive moment keeps the tentative words and says why [control:voice-companion-left]")
    func inactiveMomentKeepsTheTentativeWords() async throws {
        let backend = FakeDictationBackend()
        let (store, words) = try await listeningPage(backend)
        try await waitForClientCondition { words.draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Show my calendar"))
        session.emit(.volatile("for Friday"))
        try await waitForClientCondition { !words.draft.partial.isEmpty }
        await store.handleScenePhaseChange(.inactive)
        #expect(!words.canListen(on: store))
        words.stopListening(on: store)
        #expect(words.draft.text == "Show my calendar for Friday")
        #expect(words.draft.problem?.key == "You left Vetro, so it stopped listening.")
        await store.disconnect(reason: "test complete")
    }

    @Test("A password field gets no microphone and no words from this page [control:voice-companion-password]")
    func passwordFieldGetsNothing() async throws {
        let backend = FakeDictationBackend()
        let (store, words) = try await listeningPage(backend)
        try await waitForClientCondition { words.draft.phase == .listening }
        store.handleIncomingTextFocus(TextFocus(field: 8, isOneLine: true, isPassword: true, cursor: nil))
        #expect(store.companionField == nil && !store.canUseCompanion && !words.canListen(on: store))
        store.insertCompanionDraft("Show my calendar", field: 8)
        #expect(store.companion.pending == nil)
        await store.disconnect(reason: "test complete")
    }

    private func listeningPage(
        _ backend: FakeDictationBackend,
        prepare: (FakeDictationBackend) -> Void = { _ in }
    ) async throws -> (WorkspaceStore, CompanionWords) {
        prepare(backend)
        let store = try await makeDisplayFocusClientFixture(
            productivityConfig: ClientProductivityConfiguration(dictationBackend: backend)
        ).store
        try store.handleIncomingFrontmostApp(FrontmostAppBundleID(CompanionCommand.applicationID))
        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, cursor: nil))
        let words = CompanionWords()
        words.fieldChanged(to: store.companionField)
        words.touch(.tap, on: store) { store.companionField == 7 }
        return (store, words)
    }

    @Test("An inactive moment keeps the field of the app and its words [control:voice-companion-field]")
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
