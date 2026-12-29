import AppKit
import SwiftUI
import Synchronization
import Testing
import Vision
@testable import VetroHost

extension DesktopAskTests {
    enum DetectorFailure: CaseIterable { case unavailable, noResult, bothUnavailable }

    @Test("A ticket remains readable after one or both accurate detectors fail", arguments: DetectorFailure.allCases)
    func scanTicket(_ failure: DetectorFailure) async throws {
        let picture = try exampleImage()
        let frame = CGRect(x: -650, y: 25, width: 500, height: 300)
        let result = await DesktopImageReader.recognize(picture, frame: frame, using: { image, detector in
            if detector == .automatic, failure == .noResult { return nil }
            if detector == .automatic || (detector == .cpu && failure == .bothUnavailable) {
                throw CocoaError(.featureUnsupported)
            }
            return try DesktopImageReader.scan(image, on: detector)
        })
        let reading = try #require(result)
        #expect(!reading.isPartial)
        #expect(reading.rows.map(\.text) == ["Train to Bristol", "Platform 6", "Departure 10:15"])
        #expect(reading.rows.allSatisfy { frame.contains($0.box) })
    }

    enum ScanCase: CaseIterable {
        case unavailable, noResult, revoked, revokedOnRetry, empty, allFailed, cancelled, detectorCancelled
        case retryCancelled, retryEmpty, uncertain, revokedBeforeFast

        var attempts: [DesktopImageReader.Detector] {
            switch self {
            case .unavailable, .noResult, .revokedOnRetry, .retryCancelled, .retryEmpty, .revokedBeforeFast:
                [.automatic, .cpu]
            case .revoked, .empty, .cancelled, .detectorCancelled, .uncertain: [.automatic]
            case .allFailed: [.automatic, .cpu, .fast]
            }
        }
    }

    @Test("A failed text detector can retry the same image only while permitted", arguments: ScanCase.allCases)
    func scanFallback(_ sample: ScanCase) async throws {
        let picture = try exampleImage()
        let frame = CGRect(x: -650, y: 25, width: 500, height: 300)
        let allowed = Mutex(true)
        let attempts = Mutex<[DesktopImageReader.Detector]>([])
        let box = CGRect(x: 0.1, y: 0.4, width: 0.6, height: 0.1)
        let scan: DesktopImageReader.Scan = { image, detector in
            #expect(image === picture)
            attempts.withLock { $0.append(detector) }
            if detector == .automatic {
                switch sample {
                case .revoked: allowed.withLock { $0 = false }
                case .empty: return []
                case .uncertain: return [.init(text: "Platform 8", box: box, confidence: 0.5)]
                case .noResult: return nil
                case .cancelled: throw CancellationError()
                case .detectorCancelled: throw NSError(
                        domain: VNErrorDomain,
                        code: VNErrorCode.requestCancelled.rawValue
                    )
                default: break
                }
                throw CocoaError(.featureUnsupported)
            }
            if sample == .revokedOnRetry || sample == .revokedBeforeFast { allowed.withLock { $0 = false } }
            if sample == .allFailed || sample == .revokedBeforeFast { throw CocoaError(.featureUnsupported) }
            if sample == .retryCancelled { throw CancellationError() }
            if sample == .retryEmpty { return [] }
            return [.init(text: "Platform 6", box: box, confidence: 0.6)]
        }
        let result = await DesktopImageReader.recognize(
            picture, frame: frame, using: scan, while: { allowed.withLock { $0 } }
        )
        #expect(attempts.withLock { $0 } == sample.attempts)
        try checkScan(result, for: sample, in: frame)
    }

    private func checkScan(_ result: DesktopReading?, for sample: ScanCase, in frame: CGRect) throws {
        switch sample {
        case .unavailable, .noResult:
            let reading = try #require(result)
            #expect(!reading.isPartial)
            let row = try #require(reading.answer("Platform").rows.first)
            #expect(row.text == "Platform 6" && frame.contains(row.box))
        case .empty, .retryEmpty, .uncertain:
            #expect(result?.rows.isEmpty == true)
            #expect(result?.isPartial == (sample == .uncertain))
        case .revoked, .revokedOnRetry, .allFailed, .cancelled, .detectorCancelled, .retryCancelled, .revokedBeforeFast:
            #expect(result == nil)
        }
    }

    enum VerificationCase: CaseIterable {
        case agreed, changed, moved, missing, extra, weak, weakOnRetry
        case revoked, revokedOnRetry, cancelled, failed, empty
    }

    @Test("Fast recognition needs matching text and positions from one capture", arguments: VerificationCase.allCases)
    func verifyFastScan(_ sample: VerificationCase) async throws {
        typealias Line = DesktopImageReader.Line
        let picture = try exampleImage()
        let frame = CGRect(x: -650, y: 25, width: 500, height: 300)
        let allowed = Mutex(true)
        let attempts = Mutex<[DesktopImageReader.Detector]>([])
        let box = CGRect(x: 0.1, y: 0.4, width: 0.6, height: 0.1)
        let title = Line(text: "Train", box: box.offsetBy(dx: 0, dy: 0.3), confidence: 0.5)
        let line = Line(text: "Platform 6", box: box, confidence: sample == .weak ? 0.49 : 0.5)
        let scan: DesktopImageReader.Scan = { image, detector in
            let attempt = attempts.withLock {
                $0.append(detector)
                return $0.count
            }
            guard detector == .fast else { return nil }
            if attempt == 3 {
                #expect(image === picture)
                if sample == .revoked { allowed.withLock { $0 = false } }
                if sample == .cancelled { throw CancellationError() }
                if sample == .empty { return [] }
                return sample == .extra ? [title] : [title, line]
            }
            #expect(image.width != picture.width && image.height != picture.height)
            if sample == .revokedOnRetry { allowed.withLock { $0 = false } }
            if sample == .failed { return nil }
            if sample == .missing { return [title] }
            return [title, Line(
                text: sample == .changed ? "Platform 8" : "Platform 6",
                box: box.offsetBy(dx: 0, dy: sample == .moved ? 0.06 : 0.001),
                confidence: sample == .weakOnRetry ? 0.49 : 0.5
            )]
        }
        let result = await DesktopImageReader.recognize(
            picture, frame: frame, using: scan, while: { allowed.withLock { $0 } }
        )
        let stopped = [.revoked, .cancelled, .empty].contains(sample)
        let expected: [DesktopImageReader.Detector] = [.automatic, .cpu, .fast] + (stopped ? [] : [.fast])
        #expect(attempts.withLock { $0 } == expected)
        try checkVerification(result, for: sample)
    }

    private func checkVerification(_ result: DesktopReading?, for sample: VerificationCase) throws {
        switch sample {
        case .revoked, .revokedOnRetry, .cancelled, .failed:
            #expect(result == nil)
        case .empty:
            #expect(result?.rows.isEmpty == true)
        case .agreed:
            let reading = try #require(result)
            #expect(!reading.isPartial)
            #expect(reading.rows.map(\.text) == ["Train", "Platform 6"])
            #expect(reading.rows.last?.box == CGRect(x: -600, y: 175, width: 300, height: 30))
        case .changed, .moved, .missing, .extra, .weak, .weakOnRetry:
            let reading = try #require(result)
            #expect(reading.isPartial)
            #expect(reading.rows.map(\.text) == ["Train"])
            #expect(reading.answer("Read the first row").rows.isEmpty)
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
