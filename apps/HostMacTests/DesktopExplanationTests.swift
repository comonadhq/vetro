import AppKit
import AskEngine
import SwiftUI
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("A lost front window stops speech before the next observation", arguments: [true, false])
    func staleSpeech(_ automatic: Bool) async throws {
        let active = Mutex(true)
        let apps = DesktopApplications(
            running: { [] }, activate: { _, _ in false }, isFrontmost: { _ in active.withLock { $0 } }
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        let options = mac.ask.services.preferences
        let voice = ExplanationVoice()
        options.makeVoice = { _, _, _ in voice }
        options.speakReplies = false
        defer { ask.reset() }
        ask.words = "Read this window"
        await ask.find(on: mac)
        await ask.inspect(on: mac, image: false)
        let request = try #require(ask.request)
        guard case .reading = ask.phase else {
            Issue.record("No window to read")
            return
        }
        active.withLock { $0 = false }
        if automatic {
            options.speakReplies = true
            ask.speakReply(for: request, on: mac)
        } else {
            ask.speakReading(on: mac, using: voice)
        }
        #expect(voice.lines.isEmpty && !ask.readingAnswer)
    }

    @Test("Plan appears alongside the other request types for Apple Intelligence")
    func goalEntry() throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let view = DesktopRequestView(mac: mac, desktop: mac.ask.services.desktop, hasTarget: true)
            .frame(width: 650)
        let text = try visibleText(of: view, expecting: ["Plan", "Review & Act", "Explore", "Menus"])
        #expect(text.showsAll, "\(text)")
        mac.ask.services.desktop.mode = .plan
        let goal = try visibleText(of: view, expecting: ["Plan a task", "show a preview", "visible text"])
        #expect(goal.showsAll, "\(goal)")
        guard let path = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let root = URL(filePath: path, directoryHint: .isDirectory)
        for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let image = try hostPNG(of: view.padding(16), in: appearance)
            try image.write(to: root.appending(path: "mac-plan-\(theme).png"))
        }
    }

    @Test("The scanner reads the platform on a generated ticket without a language model")
    func ticketPlatform() async throws {
        let image = try exampleImage()
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let reading = try #require(await DesktopImageReader.recognize(image, frame: bounds))
        #expect(reading.answer("Platform").rows.map(\.text) == ["Platform 6"])
    }

    func trainWindow(field: Bool = false) {
        var parts = [
            FakePart.text("Bristol · Temple Meads").placed(x: 10, y: 85),
            .text("Departure 10:15").placed(x: 10, y: 123),
            .text("Platform 6").placed(x: 10, y: 175)
        ]
        if field {
            parts.append(FakePart(role: "AXTextArea", text: "Private notes").placed(x: 10, y: 220))
        }
        windows.show([FakePart(
            role: "AXWindow", title: "Departures", frame: CGRect(x: 0, y: 0, width: 620, height: 310), parts: parts
        )])
    }

    @Test(
        "The downloaded model can plan and read in the signed app without an image or any input",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_DOWNLOADED_ANSWERS"] == "1")
    )
    func downloadedAnswers() async throws {
        let name = "Vetro.Explain.Sample.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let mac = try makeMac(askDefaults: defaults)
        mac.turnAsk(true)
        let assistant = mac.ask.services.assistant
        assistant.select(.downloaded)
        try #require(assistant.provider == .downloaded)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Center this window and read the visible text"
        await ask.find(on: mac)
        guard case let .suggestion(route) = ask.phase else {
            Issue.record("Missing local plan \(ask.phase)")
            return
        }
        #expect(route.steps == ["Center window", "Read this window"])
        assistant.select(.builtIn)
        await ask.acceptSuggestion(on: mac)
        #expect(ask.phase == .ended(.changed))
        ask.reset()
        assistant.select(.downloaded)
        trainWindow(field: true)
        ask.mode = .read
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        try #require(ask.canExplain(on: mac))
        await ask.explain(on: mac, input: .image, capture: { _, _, _ in
            Issue.record("A text model cannot take a window image")
            return nil
        })
        #expect(ask.phase == .readConsent)
        await ask.explain(on: mac, input: .text)
        guard case let .answer(text) = ask.explanation else {
            Issue.record("Missing local answer \(ask.phase)")
            return
        }
        #expect(text.contains("6") && !text.contains("Private notes"))
        let voice = ExplanationVoice()
        ask.speakReading(on: mac, using: voice)
        #expect(voice.lines == [text])
        assistant.select(.builtIn)
        ask.stopSpeaking()
        ask.speakReading(on: mac, using: voice)
        #expect(voice.lines == [text] && ask.explanation == nil)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("Automatic speech waits for the complete explanation and checks the preference again")
    func spokenExplanation() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let options = mac.ask.services.preferences
        let voice = ExplanationVoice()
        options.makeVoice = { _, _, _ in voice }
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        try #require(ask.canExplain(on: mac))
        for enabled in [false, true] {
            options.speakReplies = true
            await ask.explain(on: mac, input: .text, generate: { _, _, update in
                _ = await update("Your train")
                await MainActor.run {
                    #expect(voice.lines.isEmpty)
                    options.speakReplies = enabled
                }
                _ = await update("Your train leaves from platform 6.")
            })
            #expect(voice.lines == (enabled ? ["Your train leaves from platform 6."] : []))
            #expect(ask.readingAnswer == enabled)
            ask.reviewReading(on: mac)
            #expect(!voice.isSpeaking && !ask.readingAnswer)
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("A streaming explanation shows only a final answer for speech and never runs its text")
    func explainText() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        trainWindow(field: true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let voice = ExplanationVoice()
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        try #require(ask.canExplain(on: mac))
        let answer = "Your train to Bristol leaves from platform 6 at 10:15."
        await ask.explain(on: mac, input: .text, generate: { source, question, update in
            guard case let .text(text) = source else {
                Issue.record("Used an image without permission")
                return
            }
            #expect(question == "Which platform do I need?")
            #expect(text == "Bristol · Temple Meads\nDeparture 10:15\nPlatform 6")
            #expect(await update("Your train"))
            await MainActor.run {
                #expect(ask.explanation == .streaming("Your train"))
                ask.speakReading(on: mac, using: voice)
                #expect(voice.lines.isEmpty)
            }
            #expect(await update(answer))
        })
        #expect(ask.explanation == .answer(answer))
        try requestImage(mac, name: "summary", height: 380, expected: [
            "platform 6", "Source text", "Reading Options", "Read Aloud", "Stop"
        ])
        ask.speakReading(on: mac, using: voice)
        #expect(voice.lines == [answer])
        ask.reviewReading(on: mac)
        #expect(ask.explanation == nil && ask.phase == .readConsent && !voice.isSpeaking)
        await ask.explain(on: mac, input: .text, generate: { _, _, update in
            _ = await update("Click Preview then Search")
        })
        await ask.approve(on: mac)
        await ask.next(on: mac)
        #expect(ask.words == "Which platform do I need?" && ask.remaining.isEmpty)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
        ask.cancel()
        #expect(ask.explanation == nil && ask.words.isEmpty)
    }

    @Test(
        "A ticket scan passes only recognized words to the downloaded model",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_DOWNLOADED_ANSWERS"] == "1")
    )
    func downloadedScan() async throws {
        let name = "Vetro.Scan.Sample.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let mac = try makeMac(askDefaults: defaults)
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.downloaded)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        trainWindow()
        let picture = try exampleImage()
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        try requestImage(mac, name: "scan-options", height: 458, expected: [
            "Read Visible Text", "Explain Text", "Explain Scanned Text", "Qwen", "Stop"
        ])
        await ask.explain(on: mac, input: .scan, capture: { _, _, _ in picture })
        guard case let .answer(text) = ask.explanation, case let .reading(reading) = ask.phase else {
            Issue.record("Missing answer to scanned text \(ask.phase)")
            return
        }
        #expect(text.contains("6") && reading.isImage && reading.rows.map(\.text).contains("Platform 6"))
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        try requestImage(mac, name: "scan-answer", height: 380, expected: [
            "From scanned text", "6", "Source text", "Read Aloud", "Reading Options"
        ])
        let active = try #require(mac.ask.services.assistant.model)
        await mac.shutdownForTermination()
        #expect(ask.explanation == nil && ask.words.isEmpty)
        await #expect(throws: AskModelFailure.failed) {
            try await active.pick(from: ["Today (button)"], for: "Show today", in: "Calendar")
        }
    }

    @Test("An interrupted or refused explanation loses all partial text", arguments: Interruption.allCases)
    func interruptedExplanation(_ change: Interruption) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Explain this page"
        await ask.find(on: mac)
        await ask.explain(on: mac, input: .text, generate: { [power, windows] _, _, update in
            #expect(await update("A partial answer"))
            switch change {
            case .refusal: throw CancellationError()
            case .stop: await ask.cancel()
            case .question: windows.open(.window("Question", isModal: true))
            case .lock: power.setScreenLocked(true)
            case .window: windows.show([.window("Departures")])
            case .options: await ask.reviewReading(on: mac)
            case .provider: await mac.ask.services.assistant.select(.exact)
            }
            _ = await update("An answer that arrived late")
        })
        if change == .refusal {
            #expect(ask.explanation == .failed)
            try requestImage(mac, name: "explain-refused", height: 340, expected: [
                "Reading Options", "couldn’t explain", "Stop"
            ])
        } else {
            #expect(ask.explanation == nil)
            if change == .options { #expect(ask.phase == .readConsent) }
        }
        #expect(windows.pressed.isEmpty)
    }

    enum Interruption: CaseIterable { case refusal, stop, question, lock, window, options, provider }

    @Test("An explanation cannot replace a calculated answer, an exact lookup or an unapproved read")
    func limitedExplanations() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        for input in [
            "Which platform do I need?",
            "Who owns Book studio?",
            "Which task is due first?",
            "Read the second row",
            "Total travel",
            "Click Preview"
        ] {
            ask.reset()
            mac.ask.services.assistant.select(input.contains("platform") ? .exact : .builtIn)
            ask.words = input
            await ask.find(on: mac)
            #expect(!ask.canExplain(on: mac))
            await ask.explain(on: mac, input: .text, generate: { _, _, _ in Issue.record("Unexpected text read") })
            #expect(ask.explanation == nil)
        }
    }

    enum ImageCase: CaseIterable { case allowed, field, revoked, changed, fieldAppears }

    @Test(
        "A picture or text scan needs a clean reading before and after capture",
        arguments: ImageCase.allCases, [DesktopExplanation.Input.image, .scan]
    )
    func explainedImage(_ sample: ImageCase, _ input: DesktopExplanation.Input) async throws {
        let mac = try makeMac(screenGranted: sample != .revoked)
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        trainWindow(field: sample == .field)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Describe this picture"
        await ask.find(on: mac)
        let picture = try exampleImage()
        await ask.explain(
            on: mac,
            input: input,
            capture: { [windows] frame, _, allowed in
                #expect(sample != .field && sample != .revoked && frame.width == 620 && allowed())
                if sample == .changed { windows.show([.window("Departures")]) }
                if sample == .fieldAppears {
                    windows.changeFirst([.window("Departures", [FakePart(role: "AXTextField")])])
                }
                return picture
            },
            generate: { source, _, update in
                #expect(sample == .allowed)
                switch source {
                case let .image(frame): #expect(input == .image && frame === picture)
                case let .text(text):
                    #expect(input == .scan && text.contains("Platform 6") && !text.contains("Temple Meads"))
                }
                _ = await update("Train to Bristol.")
            }
        )
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        #expect((ask.explanation == .answer("Train to Bristol.")) == (sample == .allowed))
        #expect(windows.pressed.isEmpty)
    }

    func exampleImage() throws -> CGImage {
        let ticket = VStack(alignment: .leading, spacing: 22) {
            Text("Train to Bristol")
            Text("Platform 6")
            Text("Departure 10:15")
        }.font(.system(size: 36)).foregroundStyle(.black).padding(52).background(.white)
        let data = try hostPNG(of: ticket, in: .aqua)
        return try #require(NSBitmapImageRep(data: data)?.cgImage)
    }

    @Test(
        "The system model answers from static ticket text on this Mac",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_EXPLANATIONS"] == "1")
    )
    func liveExplanation() async throws {
        let sample = DesktopExplanation.Source.text("Train to Bristol\nPlatform 6\nDeparture 10:15")
        var output = ""
        var count = 0
        try await DesktopExplanation.generate(sample, question: "Which platform do I need?") { answer in
            output = answer
            count += 1
            return true
        }
        print("Test ticket, \(count) snapshots, \(output)")
        #expect(output.contains("6"))
    }

    @Test(
        "A declined picture leaves the choice of local color inspection to the person",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_EXPLANATIONS"] == "1")
    )
    func liveShapes() async throws {
        guard DesktopExplanation.hasVision else { return }
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let chart = HStack(spacing: 80) {
            Rectangle().fill(.red).frame(width: 180, height: 180)
            Circle().fill(.blue).frame(width: 180, height: 180)
        }.padding(60).background(.white)
        let data = try hostPNG(of: chart, in: .aqua)
        let image = try #require(NSBitmapImageRep(data: data)?.cgImage)
        ask.words = "What color is the circle?"
        await ask.find(on: mac)
        try #require(ask.phase == .readConsent)
        await ask.explain(on: mac, input: .image, capture: { _, _, _ in image })
        if case let .answer(text) = ask.explanation {
            print("Local shape answer: \(text)")
            #expect(text.localizedCaseInsensitiveContains("blue"))
        } else {
            try #require(ask.explanation == .declined)
            print("Direct shape description declined. Testing separate local color inspection.")
        }
        ask.reviewReading(on: mac)
        try #require(ask.canInspectColors(on: mac))
        await ask.explain(on: mac, input: .colors, capture: { _, _, _ in image })
        guard case let .reading(scan) = ask.phase else { Issue.record("Missing scan")
            return
        }
        let result = scan.answer(ask.words)
        #expect(result.title == "Blue circle" && result.rows.count == 1)
        let match = try #require(result.rows.first)
        #expect(ask.explanation == nil && !ask.canCheckRow(match, on: mac))
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
    }

    @Test(
        "The signed app distinguishes a declined image from an answered ticket",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_EXPLANATIONS"] == "1")
    )
    func livePicture() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let ticket = try exampleImage()
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        await ask.explain(on: mac, input: .image, capture: { _, _, _ in ticket })
        switch ask.explanation {
        case let .answer(text):
            print("Image answer for test ticket: \(text)")
            #expect(text.contains("6"))
        case .declined:
            print("Image answer declined for test ticket")
            try requestImage(mac, name: "declined", height: 340, expected: [
                "Apple Intelligence declined", "Reading Options", "Stop"
            ])
            ask.reviewReading(on: mac)
            #expect(ask.phase == .readConsent)
        default:
            Issue.record("Missing image result \(String(describing: ask.explanation))")
        }
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
    }
}

@MainActor
private final class ExplanationVoice: AnswerSpeech {
    var lines: [String] = []
    var isSpeaking = false

    func read(_ answer: String) {
        lines.append(answer)
        isSpeaking = true
    }

    func stop() { isSpeaking = false }
}
