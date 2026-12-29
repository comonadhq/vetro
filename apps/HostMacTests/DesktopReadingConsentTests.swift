import AppKit
import SwiftUI
import Synchronization
import Testing
import Vision
@testable import VetroHost

extension DesktopAskTests {
    enum ScanCase: CaseIterable {
        case unavailable, noResult, revoked, revokedOnRetry, empty, bothFailed, cancelled, detectorCancelled

        var retries: Bool {
            switch self {
            case .unavailable, .noResult, .revokedOnRetry, .bothFailed: true
            case .revoked, .empty, .cancelled, .detectorCancelled: false
            }
        }
    }

    @Test("A failed text detector can retry the same image only while permitted", arguments: ScanCase.allCases)
    func scanFallback(_ sample: ScanCase) async throws {
        let picture = try exampleImage()
        let frame = CGRect(x: -650, y: 25, width: 500, height: 300)
        let allowed = Mutex(true)
        let attempts = Mutex<[DesktopImageReader.Processor]>([])
        let scan: DesktopImageReader.Scan = { image, processor in
            #expect(image === picture)
            attempts.withLock { $0.append(processor) }
            if processor == .automatic {
                switch sample {
                case .revoked: allowed.withLock { $0 = false }
                case .empty: return []
                case .noResult: return nil
                case .cancelled: throw CancellationError()
                case .detectorCancelled: throw NSError(
                        domain: VNErrorDomain,
                        code: VNErrorCode.requestCancelled.rawValue
                    )
                case .unavailable, .bothFailed, .revokedOnRetry: break
                }
                throw CocoaError(.featureUnsupported)
            }
            if sample == .bothFailed { throw CocoaError(.featureUnsupported) }
            if sample == .revokedOnRetry { allowed.withLock { $0 = false } }
            return try DesktopImageReader.scan(image, on: processor)
        }
        let result = await DesktopImageReader.recognize(
            picture, frame: frame, using: scan, while: { allowed.withLock { $0 } }
        )
        #expect(attempts.withLock { $0 } == (sample.retries ? [.automatic, .cpu] : [.automatic]))
        switch sample {
        case .unavailable, .noResult:
            let reading = try #require(result)
            #expect(!reading.isPartial)
            let row = try #require(reading.answer("Platform").rows.first)
            #expect(row.text == "Platform 6" && frame.contains(row.box))
        case .empty: #expect(result?.rows.isEmpty == true)
        case .revoked, .revokedOnRetry, .bothFailed, .cancelled, .detectorCancelled: #expect(result == nil)
        }
    }

    @Test("A question identifies the model that can suggest a row and stops if that model changes")
    func rowSuggestionConsent() async throws {
        let mac = try makeMac(model: FixedAnswer("Platform 6"))
        mac.turnAsk(true)
        trainWindow()
        let assistant = mac.ask.services.assistant
        assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        let request = try #require(ask.request)
        try requestImage(mac, name: "row-suggestion", height: 458, expected: [
            "Read Visible Text Once", "Apple Intelligence", "suggest a row"
        ])
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await ask.confirmReading(.labels, for: request, provider: .builtIn, on: mac)
        guard case let .reading(result) = ask.phase else {
            Issue.record("Missing row suggestion")
            return
        }
        #expect(result.answer(ask.words).rows.map(\.text) == ["Platform 6"])
        assistant.select(.exact)
        #expect(!ask.canContinue(request, on: mac))
        #expect(ask.phase == .ended(.changed))
    }

    @Test("The next read names the source before taking another picture or reading more text")
    func repeatReadingSource() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Read this window"
        await ask.find(on: mac)
        try #require(ask.phase == .readConsent)
        for image in [false, true] {
            ask.phase = .reading(DesktopReading([], image: image, partial: false))
            #expect(ask.statusLine == (image ? "One window image" : "Visible text"))
            try requestImage(
                mac,
                name: image ? "repeat-image" : "repeat-text",
                height: 388,
                expected: [image ? "Scan Image Again" : "Read Text Again", "Read Aloud", "Stop"]
            )
        }
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
    }

    @Test("A delayed repeat cannot read a replacement request even when its rows match")
    func repeatReadingRequest() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Read this window"
        await ask.find(on: mac)
        let first = try #require(ask.request)
        await ask.confirmReading(.labels, for: first, provider: .exact, on: mac)
        guard case let .reading(result) = ask.phase else {
            Issue.record("Missing reading")
            return
        }
        ask.reset()
        ask.words = "Read this window"
        await ask.find(on: mac)
        let second = try #require(ask.request)
        await ask.confirmReading(.labels, for: second, provider: .exact, on: mac)
        try #require(ask.phase == .reading(result))
        let before = windows.state.withLock { $0.rolesOfReadTexts.count }
        await ask.readAgain(result, for: first, provider: .exact, on: mac)
        await ask.readAgain(result, for: second, provider: .builtIn, on: mac)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.count } == before)
        await ask.readAgain(result, for: second, provider: .exact, on: mac)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.count } > before)
    }

    @Test("A reading choice cannot use a new window request, a different model or a revoked image permission")
    func readingConsent() async throws {
        let mac = try makeMac(screenGranted: false)
        mac.turnAsk(true)
        trainWindow()
        let assistant = mac.ask.services.assistant
        assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Summarize this window"
        await ask.find(on: mac)
        let first = try #require(ask.request)
        #expect(ask.readingChoices(on: mac) == [.labels, .explain(.text)])
        await ask.confirmReading(.scan, for: first, provider: .builtIn, on: mac)
        #expect(ask.phase == .readConsent)
        assistant.select(.exact)
        #expect(ask.readingChoices(on: mac) == [.labels])
        await ask.confirmReading(.labels, for: first, provider: .builtIn, on: mac)
        #expect(ask.phase == .readConsent)
        ask.reset()
        ask.words = "Read this window"
        await ask.find(on: mac)
        let second = try #require(ask.request)
        await ask.confirmReading(.labels, for: first, provider: .exact, on: mac)
        #expect(ask.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await ask.confirmReading(.labels, for: second, provider: .exact, on: mac)
        #expect(!windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        #expect(ask.readingChoices(on: mac).isEmpty)
    }

    @Test("A narrow reading panel fits the text and image options without accessing the window")
    func narrowReading() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        trainWindow()
        ask.words = "Summarize this window"
        await ask.find(on: mac)
        let request = try #require(ask.request)
        let consent = DesktopReadingConsent(mac: mac, desktop: ask, request: request, work: .constant(nil))
            .frame(width: 310)
            .padding(14)
        let text = try visibleText(of: consent, expecting: [
            "Read Visible Text", "Explain Scanned Text", "Explain Text Once"
        ])
        #expect(text.showsAll, "\(text)")
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        guard let path = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let image = try hostPNG(of: consent, in: .darkAqua)
        try image.write(to: URL(filePath: path).appending(path: "mac-consent-narrow.png"))
    }

    @Test("A retired pointer tint falls back to blue without changing the other preferences")
    func pointerTint() throws {
        let name = "Vetro.Pointer.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("orange", forKey: "uk.co.comonad.vetro.host.desktop.tint")
        let options = DesktopPreferences(defaults)
        #expect(options.tint == .blue)
        options.tint = .violet
        #expect(DesktopPreferences(defaults).tint == .violet)
    }
}
