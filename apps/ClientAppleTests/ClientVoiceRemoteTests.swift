import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test("Voice remote sends encrypted Ask over Noise_IKpsk2 after biometric check")
    func voiceRemoteDispatchesEncryptedAsk() async throws {
        let phone = try await askPhone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        await phone.store.voiceRemote.handleTranscript("press Save", on: phone.store)
        #expect(phone.store.voiceRemote.lastTranscript == "press Save")
        #expect(await phone.requests().isEmpty)
        try await phone.finishCheck(.authenticated)
        try await waitForCondition { await !phone.requests().isEmpty }
        #expect(try await phone.requests().first?.request == .start(AskText("press Save")))

        await phone.store.stopAsk()
        let backend = FakeDictationBackend()
        phone.store.voiceRemote.startListening(on: phone.store, guidance: true, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Preview"))
        await phone.store.voiceRemote.finishListening()
        try await waitForClientCondition { phone.store.ask.checkTask != nil }
        try await phone.finishCheck(.authenticated)
        try await waitForCondition {
            await phone.requests().contains { $0.request == (try? .locate(AskText("Preview"))) }
        }
    }

    @Test("Voice remote never approves an open ApprovalRequest and pauses immediately on arrival")
    func voiceRemoteNeverApprovesOpenApproval() async throws {
        let phone = try await askPhone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        let id = try await phone.start("press Save")
        let backend = FakeDictationBackend()
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }

        _ = try await phone.receiveStep(id)
        try await waitForClientCondition { phone.store.isApprovalPanelOpen }
        #expect(phone.store.voiceRemote.phase == .pausedForApproval)
        #expect(!phone.store.voiceRemote.isActive)

        for phrase in ["approve", "yes", "confirm", "go ahead", "do it", "approve step"] {
            await phone.store.voiceRemote.handleTranscript(phrase, on: phone.store)
            #expect(await phone.answers().isEmpty, "Voice phrase '\(phrase)' must never approve")
            #expect(phone.store.approvalCard?.phase == .asking)
            #expect(phone.store.voiceRemote.notice != nil)
        }
        #expect(await phone.answers().isEmpty)
    }

    @Test("Voice remote leading halt stops active Ask while dictation stays literal")
    func voiceRemoteHaltStopsActiveAsk() async throws {
        let phone = try await askPhone()
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        // S8/S12: Multilingual leading halts & quoted halts match Host rules while dictation stays literal.
        #expect(ClientVoiceRemote.isHaltPhrase("Stop please"))
        #expect(ClientVoiceRemote.isHaltPhrase("Please cancel that"))
        #expect(ClientVoiceRemote.isHaltPhrase("Detente"))
        #expect(ClientVoiceRemote.isHaltPhrase("Fermati"))
        #expect(ClientVoiceRemote.isHaltPhrase("Basta"))
        #expect(ClientVoiceRemote.isHaltPhrase("Stop “Enter”"))
        #expect(ClientVoiceRemote.isHaltPhrase("Cancel “Rewrite”"))
        #expect(!ClientVoiceRemote.isHaltPhrase("Type stop now"))
        #expect(!ClientVoiceRemote.isHaltPhrase("Type “stop” into Search"))
        #expect(!ClientVoiceRemote.isHaltPhrase("在标题中输入停止"))
        #expect(!ClientVoiceRemote.isHaltPhrase("Fill Title within 停止"))

        let id = try await phone.start("press Save")
        await phone.store.voiceRemote.handleTranscript("Stop please", on: phone.store)
        try await waitForCondition {
            await phone.requests().contains { $0.id == id && $0.request == .stop }
        }
        #expect(phone.store.ask.id == nil)
    }

    @Test("Voice remote resets on mic denial, cancels on front-app drift and stops on security boundaries")
    func voiceRemoteRespectsSecurityBoundaries() async throws {
        let phone = try await askPhone(.on)
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        // S7: Finishing while still preparing resets phase to idle cleanly.
        let preparingBackend = FakeDictationBackend()
        preparingBackend.suspendNextStartDuringPreparation()
        phone.store.voiceRemote.startListening(on: phone.store, backend: preparingBackend)
        await preparingBackend.waitUntilPreparationEntered()
        await phone.store.voiceRemote.finishListening()
        preparingBackend.resumePreparation()
        #expect(phone.store.voiceRemote.phase == .idle)
        #expect(!phone.store.voiceRemote.isActive)

        // S7: Denied microphone resets phase to idle and surfaces error notice.
        let deniedBackend = FakeDictationBackend()
        deniedBackend.setPermission(.microphoneDenied)
        phone.store.voiceRemote.startListening(on: phone.store, backend: deniedBackend)
        try await waitForClientCondition { phone.store.voiceRemote.phase == .idle }
        #expect(!phone.store.voiceRemote.isActive)
        #expect(phone.store.voiceRemote.notice != nil)

        // S9: Frontmost-app bundle change mid-dictation cancels remote without dispatching.
        let backend = FakeDictationBackend()
        let notesID = try FrontmostAppBundleID("com.apple.Notes")
        let safariID = try FrontmostAppBundleID("com.apple.Safari")
        try await phone.transport.enqueueControl(.frontmostApp(notesID))
        try await waitForClientCondition { phone.store.frontmostAppBundleID == notesID }
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }
        try await phone.transport.enqueueControl(.frontmostApp(safariID))
        try await waitForClientCondition { phone.store.frontmostAppBundleID == safariID }
        backend.latestSession?.emit(.finalized("press Save"))
        await phone.store.voiceRemote.finishListening()
        try await waitForClientCondition { !phone.store.voiceRemote.isActive }
        #expect(phone.store.ask.checkTask == nil)
        #expect(await phone.requests().isEmpty)

        // Input block stops active remote.
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }
        phone.store.handleIncomingInputBlock(.passwordField)
        #expect(!phone.store.voiceRemote.isActive)
        await phone.store.voiceRemote.handleTranscript("press Save", on: phone.store)
        #expect(phone.store.ask.checkTask == nil)
        #expect(await phone.requests().isEmpty)

        // Background + Face ID lock stops active remote.
        phone.store.handleIncomingInputBlock(nil)
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }
        await phone.store.handleScenePhaseChange(.background)
        #expect(!phone.store.voiceRemote.isActive)
        await phone.store.voiceRemote.handleTranscript("press Save", on: phone.store)
        #expect(phone.store.ask.checkTask == nil)
        #expect(await phone.requests().isEmpty)

        // View-only blocks voice remote.
        await phone.store.handleScenePhaseChange(.active)
        _ = await phone.store.unlockWithFaceID()
        phone.store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: false)
        #expect(!phone.store.voiceRemote.canRun(on: phone.store))
        await phone.store.voiceRemote.handleTranscript("press Save", on: phone.store)
        #expect(phone.store.ask.checkTask == nil)
        #expect(await phone.requests().isEmpty)

        await phone.store.disconnect(reason: "test complete")
        #expect(!phone.store.voiceRemote.isActive)
        #expect(phone.store.voiceRemote.lastTranscript.isEmpty)
    }

    @Test("Cancelling voice remote mid-capture discards finalized speech without dispatching")
    func voiceRemoteCancelDiscardsBufferedTranscript() async throws {
        let phone = try await askPhone(.on)
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        let backend = FakeDictationBackend()
        phone.store.voiceRemote.startListening(on: phone.store, guidance: false, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }
        backend.latestSession?.emit(.finalized("press Save"))
        phone.store.voiceRemote.cancelListening()
        await phone.store.voiceRemote.finishListening()
        #expect(phone.store.voiceRemote.phase == .idle)
        #expect(phone.store.ask.checkTask == nil)
        #expect(await phone.requests().isEmpty)
    }
}
