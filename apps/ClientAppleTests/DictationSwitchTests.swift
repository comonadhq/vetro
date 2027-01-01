import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Dictation in Two Languages", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct DictationSwitchTests {
    @Test(
        "A change sends the final text one time and starts the other language [control:dictation-switch-commits-once]"
    )
    func changeCommitsOneTime() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let first = try #require(phone.backend.latestSession)
            first.emit(.volatile("hel"))
            first.emit(.finalized("hello"))
            phone.store.switchDictationLanguage()
            #expect(phone.store.dictationLanguages.chipText == "DE")
            try await phone.waitForSessions(2)
            #expect(phone.backend.startedLanguages == ["en-US", "de-DE"])
            #expect(first.finishedCount == 1)

            try #require(phone.backend.latestSession).emit(.finalized("Hallo"))
            #expect(await phone.dictated(2) == ["hello", " Hallo"])
        }
    }

    @Test("Two fast taps give one new start in the first language [control:dictation-switch-twice]")
    func twoTapsStartOneTime() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            phone.store.switchDictationLanguage()
            phone.store.switchDictationLanguage()
            try await phone.waitForStarts(2)
            try await Task.sleep(for: .milliseconds(30))
            #expect(phone.backend.startedLanguages == ["en-US", "en-US"])
        }
    }

    enum End: CaseIterable {
        case stop
        case viewOnly
        case sheet
        case background
    }

    @Test(
        "A stop during one or two changes gives no new start [control:dictation-switch-stop]",
        arguments: zip(End.allCases, [1, 2, 1, 2])
    )
    func stopDuringAChange(end: End, taps: Int) async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            for _ in 0 ..< taps {
                phone.store.switchDictationLanguage()
            }
            switch end {
            case .stop: await phone.store.stopDictation()
            case .viewOnly: phone.store.cancelDictationSynchronously(reason: .viewOnly)
            case .sheet: phone.store.cancelDictationForFocusLoss(.modalPresented)
            case .background: phone.store.cancelDictationForFocusLoss(.sceneInactive)
            }
            try await Task.sleep(for: .milliseconds(30))
            #expect(phone.backend.totalStarts == 1)
            #expect(!phone.store.isDictationActive)
        }
    }

    @Test("A change during the preparation opens the microphone one time [control:dictation-switch-preparing]")
    func changeDuringThePreparation() async throws {
        try await withDictation { phone in
            phone.backend.suspendNextStartDuringPreparation()
            let start = Task { await phone.store.startDictation() }
            await phone.backend.waitUntilPreparationEntered()
            #expect(phone.backend.isLastStartAuthorized)
            phone.store.switchDictationLanguage()
            #expect(!phone.backend.isLastStartAuthorized)
            phone.backend.resumePreparation()
            await start.value
            try await phone.waitForStarts(2)
            try await waitForClientCondition(label: "the microphone") { phone.backend.openedMicrophoneCount == 1 }
            #expect(phone.backend.startedLanguages.last == "de-DE")
        }
    }

    @Test(
        "A tap with dictation off changes only the language, and View Only stops it [control:dictation-chip-view-only]"
    )
    func tapWithNoDictation() async throws {
        try await withDictation { phone in
            phone.store.press(.dictationLanguage("EN"))
            #expect(phone.store.dictationLanguages.active == "de-DE")
            phone.store.connectionState = .connected(hostName: "Mac", displays: [], hostInputEnabled: false)
            phone.store.press(.dictationLanguage("DE"))
            #expect(phone.store.dictationLanguages.active == "de-DE")
            #expect(phone.backend.totalStarts == 0)
        }
    }

    @Test("Missing files ask first and load nothing [control:dictation-download-asks]")
    func missingFilesAskFirst() async throws {
        try await withDictation { phone in
            phone.backend.setStartError(.needsDownload("de-DE"))
            await phone.store.startDictation()
            #expect(phone.store.productivity.dictationDownload == .asking("de-DE"))
            #expect(phone.store.isDictationQuestionOpen)
            #expect(phone.backend.assets.state.withLock(\.downloads).isEmpty)
            phone.store.dismissDictationDownload()
            #expect(phone.store.productivity.dictationDownload == nil)
        }
    }

    @Test(
        "A download shows its percent, is ready at the end and opens no microphone [control:dictation-download-ready]"
    )
    func downloadGetsReady() async throws {
        try await withDictation(languages: []) { phone in
            await phone.store.loadDictationCatalog()
            phone.store.chooseDictationLanguage("de-DE")
            #expect(phone.store.productivity.dictationDownload == .asking("de-DE"))
            phone.store.downloadDictationLanguage("de-DE")
            let progress = try await phone.progress()
            progress(40)
            #expect(phone.store.productivity.dictationDownload == .running("de-DE", percent: 40))
            #expect(phone.store.isDictationBannerRunning)
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.productivity.dictationDownload == .ready("de-DE"))
            #expect(phone.store.dictationLanguages.names == ["de-DE", "en-US"])
            #expect(phone.backend.openedMicrophoneCount == 0)
        }
    }

    @Test(
        "Stop ends a download at once, and a late end does nothing [control:dictation-download-stop]",
        arguments: [DictationBackendError.cancelled, nil]
    )
    func stopEndsTheDownload(lateEnd: DictationBackendError?) async throws {
        try await withDictation(languages: []) { phone in
            phone.store.downloadDictationLanguage("de-DE")
            let progress = try await phone.progress()
            let task = phone.store.productivity.dictationDownloadTask
            await phone.store.stopDictationBanner()
            #expect(phone.store.dictationBanner == nil)
            #expect(task?.isCancelled == true)
            progress(90)
            #expect(phone.store.productivity.dictationDownload == nil)
            phone.backend.assets.state.withLock { $0.failure = lateEnd }
            phone.backend.assets.finish()
            await task?.value
            #expect(phone.store.productivity.dictationDownload == nil)
            #expect(phone.store.dictationLanguages.names.isEmpty)
            #expect(phone.backend.assets.state.withLock(\.released) == ["de-DE"])
        }
    }

    @Test("A failed download leaves the language out and frees its place [control:dictation-download-fails]")
    func failedDownloadLeavesTheLanguageOut() async throws {
        try await withDictation(languages: ["en-US"]) { phone in
            phone.backend.assets.state.withLock { $0.failure = .onDeviceAssetUnavailable }
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.productivity.dictationDownload == .failed("de-DE"))
            #expect(phone.backend.assets.state.withLock(\.kept) == [DictationLanguages(["en-US"])])
            #expect(phone.store.dictationLanguages.names == ["en-US"])
            #expect(phone.backend.assets.state.withLock(\.released) == ["de-DE"])
        }
    }

    @MainActor
    struct Phone {
        let store: WorkspaceStore
        let transport: GatedOrderTransport
        let backend: FakeDictationBackend

        func waitForStarts(_ count: Int) async throws {
            try await waitForClientCondition(label: "the start of dictation") { backend.totalStarts == count }
        }

        func waitForSessions(_ count: Int) async throws {
            try await waitForClientCondition(label: "the microphone") { backend.openedMicrophoneCount == count }
        }

        func waitForTheLastWords() async throws {
            try await waitForClientCondition(label: "the last words") { store.dictationState == .finalizing }
        }

        func progress() async throws -> @MainActor @Sendable (Int) -> Void {
            try await waitForClientCondition(label: "the download") {
                backend.assets.state.withLock { $0.progress != nil }
            }
            let progress = backend.assets.state.withLock(\.progress)
            return try #require(progress)
        }

        func dictated(_ count: Int) async -> [String] {
            let deadline = ContinuousClock.now + .seconds(2)
            var texts: [String] = []
            while texts.count < count, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(2))
                texts = await transport.sentInputEvents.compactMap {
                    if case let .dictatedText(text) = $0 { text } else { nil }
                }
            }
            return texts
        }
    }

    func withDictation(
        languages: [String] = ["en-US", "de-DE"],
        lockController: FaceIDLockController? = nil,
        voiceClock: any Clock<Duration> = ContinuousClock(),
        _ body: @MainActor (Phone) async throws -> Void
    ) async throws {
        let suite = "vetro.test.dictation-switch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = FakeDictationBackend()
        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(
            defaults: defaults,
            lockController: lockController,
            dictationBackend: backend,
            voiceClock: voiceClock
        )
        fixture.store.privacy.cover = .strong
        fixture.store.setDictationLanguages(DictationLanguages(languages))
        try await body(Phone(store: fixture.store, transport: fixture.transport, backend: backend))
        await fixture.store.disconnect(reason: "test complete")
    }
}
