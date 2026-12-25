import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension DictationSwitchTests {
    @Test("The microphone during a download keeps the one download [control:dictation-download-one]")
    func microphoneDuringADownload() async throws {
        try await withDictation { phone in
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            phone.backend.setStartError(.needsDownload("de-DE"))
            await phone.store.startDictation()
            #expect(phone.store.productivity.dictationDownload == .running("de-DE", percent: 0))
            phone.store.downloadDictationLanguage("de-DE")
            try await Task.sleep(for: .milliseconds(50))
            #expect(phone.backend.assets.state.withLock(\.downloads) == ["de-DE"])
            phone.backend.assets.finish()
        }
    }

    @Test("The end of a download leaves the language that is in use [control:dictation-download-keeps-active]")
    func endOfADownloadKeepsTheActiveLanguage() async throws {
        try await withDictation(languages: ["en-US"]) { phone in
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            await phone.store.startDictation()
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.dictationLanguages.names == ["en-US", "de-DE"])
            #expect(phone.store.productivity.dictationDownload == nil)
            #expect(phone.backend.startedLanguages == ["en-US"])
        }
        try await withDictation { phone in
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.dictationLanguages.names == ["en-US", "de-DE"])
        }
    }

    @Test("A chosen language with no files asks in the sheet [control:dictation-download-chosen]")
    func chosenLanguageWithNoFiles() async throws {
        try await withDictation(languages: []) { phone in
            phone.backend.assets.state.withLock {
                $0.catalog = DictationCatalog(supported: ["en-US", "de-DE"], installed: [], phoneLanguage: "en-US")
            }
            await phone.store.loadDictationCatalog()
            phone.store.chooseDictationLanguage("en-US")
            #expect(phone.store.productivity.dictationDownload == .asking("en-US"))
            phone.store.setDictationLanguages(DictationLanguages(["en-US", "de-DE"]))
            phone.store.productivity.dictationDownload = .failed("de-DE")
            phone.store.chooseDictationLanguage("de-DE")
            #expect(phone.store.productivity.dictationDownload == .asking("de-DE"))
            #expect(phone.store.dictationLanguages.names == ["en-US", "de-DE"])
            phone.store.dismissDictationDownload()
            phone.store.chooseDictationLanguage("de-DE")
            #expect(phone.store.dictationLanguages.names == ["en-US"])
        }
    }

    @Test("App Lock closes the question and keeps a running download [control:dictation-question-lock]")
    func appLockClosesTheQuestion() async throws {
        let lockController = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        lockController.enableLock()
        try await withDictation(lockController: lockController) { phone in
            phone.store.askForDictationFiles("de-DE")
            await phone.store.handleScenePhaseChange(.background)
            #expect(phone.store.faceIDLockController.shouldBlockVideoFrames)
            #expect(!phone.store.isDictationQuestionOpen)
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            await phone.store.syncAudioLifecycleSynchronously()?.value
            #expect(phone.store.productivity.dictationDownload == .running("de-DE", percent: 0))
            phone.backend.assets.finish()
        }
    }

    @Test(
        "VoiceOver gets the end of a download, and nothing behind App Lock [control:dictation-download-spoken]",
        arguments: [DictationBackendError.onDeviceAssetUnavailable, nil]
    )
    func endOfADownloadIsSpoken(failure: DictationBackendError?) async throws {
        let lockController = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        try await withDictation(languages: ["en-US"], lockController: lockController) { phone in
            phone.backend.assets.state.withLock { $0.failure = failure }
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            #expect(phone.store.spokenDownloadEnd == nil)
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            let sentence = try #require(phone.store.spokenDownloadEnd)
            #expect(sentence.key == (failure == nil
                    ? "%@ is ready. Tap the microphone to dictate."
                    : "%@ did not download. Check the network and try again."))
            #expect(phone.store.dictationBanner == .localized(sentence))

            lockController.enableLock()
            await phone.store.handleScenePhaseChange(.background)
            #expect(phone.store.faceIDLockController.shouldBlockVideoFrames)
            #expect(phone.store.productivity.dictationDownload?.endSentence == sentence)
            #expect(phone.store.spokenDownloadEnd == nil)
        }
    }

    @Test(
        "VoiceOver gets a failed download only after the dictation [control:dictation-download-spoken-later]",
        arguments: [false, true]
    )
    func failedDownloadIsSpokenAfterTheDictation(isMicrophoneDenied: Bool) async throws {
        try await withDictation(languages: ["en-US"]) { phone in
            if isMicrophoneDenied {
                phone.backend.setPermission(.microphoneDenied)
            }
            phone.backend.assets.state.withLock { $0.failure = .onDeviceAssetUnavailable }
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            await phone.store.startDictation()
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.productivity.dictationDownload == .failed("de-DE"))
            #expect(phone.store.isDictationInUse != isMicrophoneDenied)
            #expect(phone.store.spokenDownloadEnd == nil)

            if isMicrophoneDenied {
                phone.store.dismissDictationBanner()
            } else {
                await phone.store.stopDictation()
            }
            let sentence = try #require(phone.store.spokenDownloadEnd)
            #expect(sentence.key == "%@ did not download. Check the network and try again.")
            #expect(phone.store.dictationBanner == .localized(sentence))
        }
    }

    @Test("A new download waits for the end of the stopped one [control:dictation-download-after-stop]")
    func newDownloadWaitsForTheStoppedOne() async throws {
        try await withDictation(languages: ["en-US"]) { phone in
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            phone.store.stopDictationDownload()
            phone.store.downloadDictationLanguage("de-DE")
            try await Task.sleep(for: .milliseconds(50))
            #expect(phone.backend.assets.state.withLock(\.downloads) == ["de-DE"])
            phone.backend.assets.state.withLock { $0.failure = .cancelled }
            phone.backend.assets.finish()
            try await waitForClientCondition(label: "the second download") {
                phone.backend.assets.state.withLock { $0.downloads.count == 2 && $0.gates.count == 1 }
            }
            phone.backend.assets.state.withLock { $0.failure = nil }
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.productivity.dictationDownload == .ready("de-DE"))
            #expect(phone.backend.assets.state.withLock(\.released) == ["de-DE"])
        }
    }

    @Test("A running download holds the second place [control:dictation-download-place]")
    func runningDownloadHoldsAPlace() async throws {
        try await withDictation(languages: ["en-US"]) { phone in
            phone.backend.assets.state.withLock {
                $0.catalog = DictationCatalog(
                    supported: $0.catalog.supported, installed: ["en-US", "ja-JP"], phoneLanguage: "en-US"
                )
            }
            await phone.store.loadDictationCatalog()
            #expect(phone.store.hasPlaceForDictationLanguage)
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            #expect(!phone.store.hasPlaceForDictationLanguage)
            phone.store.chooseDictationLanguage("ja-JP")
            #expect(phone.store.dictationLanguages.names == ["en-US"])
            phone.backend.assets.finish()
            await phone.store.productivity.dictationDownloadTask?.value
            #expect(phone.store.dictationLanguages.names == ["de-DE", "en-US"])
            #expect(phone.store.productivity.dictationDownload == .ready("de-DE"))
        }
    }

    @Test("A failure shows before a download, and Dismiss clears one notice [control:dictation-banner-failure]")
    func failureShowsBeforeADownload() async throws {
        try await withDictation(languages: ["en-US"]) { phone in
            phone.store.downloadDictationLanguage("de-DE")
            _ = try await phone.progress()
            phone.backend.setPermission(.microphoneDenied)
            await phone.store.startDictation()
            #expect(phone.store.dictationBanner == .localized(DictationBackendError.permissionDenied.userMessage))
            #expect(!phone.store.isDictationBannerRunning)
            phone.store.dismissDictationBanner()
            #expect(phone.store.productivity.dictationDownload == .running("de-DE", percent: 0))
            #expect(phone.store.isDictationBannerRunning)
            phone.backend.assets.finish()
        }
    }

    @Test("The banner shows the full next step on a small phone [control:dictation-banner-full-text]")
    func bannerShowsTheFullText() async throws {
        try await withDictation { phone in
            phone.store.productivity.dictationDownload = .failed("en-GB")
            let text = try await recognizeRenderedLines(
                in: WorkspaceStatusBannersOverlay(store: phone.store),
                size: CGSize(width: 375, height: 300),
                style: .light
            ).map(\.text).joined(separator: " ")
            #expect(text.contains("network and try again"), "\(text)")
        }
    }
}
