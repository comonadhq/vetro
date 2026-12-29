import AVFAudio
import Commander
import CoreProtocol
import Foundation
import Testing
import VetroLocalModel
@testable import AccessibilityReader
@testable import VetroHost

private let liveFolder = ProcessInfo.processInfo.environment["VETRO_LIVE_VOICE"]

private struct PacedSpeech: DictationInput {
    let model: OfflineSpeech
    let clock: SpokenClock
    let microphone: MacAudioInput

    func requestMicrophonePermission() async -> DictationPermissionStatus { .granted }

    func startSession(
        locale _: Locale, isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        PacedSession(model: model, clock: clock, microphone: microphone, allowed: isStillAuthorized)
    }
}

private actor SpokenClock {
    private var waiting: [Float]?
    private(set) var speechEnd: ContinuousClock.Instant?

    func play(_ samples: [Float]) {
        waiting = samples
        speechEnd = nil
    }

    func take() -> [Float]? {
        defer { waiting = nil }
        return waiting
    }

    func ended() { speechEnd = .now }
}

private final class PacedSession: DictationTranscribingSession {
    let events: AsyncStream<DictationStreamEvent>
    private let source: AsyncThrowingStream<[Float], any Error>.Continuation
    private let player: Task<Void, Never>
    private let worker: Task<Void, Never>

    init(
        model: OfflineSpeech,
        clock: SpokenClock,
        microphone: MacAudioInput,
        allowed: @escaping @MainActor @Sendable () -> Bool
    ) {
        let (stream, sink) = AsyncThrowingStream.makeStream(of: [Float].self)
        let (results, output) = AsyncStream.makeStream(of: DictationStreamEvent.self)
        (events, source) = (results, sink)
        player = Task {
            let block = 320
            var next = ContinuousClock.now
            var clip: [Float] = []
            var lastVoice = 0
            while !Task.isCancelled {
                if clip.isEmpty, let fresh = await clock.take() {
                    clip = fresh
                    lastVoice = fresh.lastIndex { abs($0) > 0.01 } ?? 0
                }
                let part = Array(clip.prefix(block)) + [Float](repeating: 0, count: max(0, block - clip.count))
                if !clip.isEmpty {
                    clip.removeFirst(min(block, clip.count))
                    lastVoice -= block
                    if lastVoice < 0, lastVoice >= -block { await clock.ended() }
                }
                microphone.hear(part)
                sink.yield(part)
                next += .milliseconds(20)
                try? await Task.sleep(until: next, clock: .continuous)
            }
        }
        worker = Task {
            await DesktopPhrases.listen(
                stream,
                allowed: allowed,
                recognize: { try await model.recognize($0, language: "en") },
                send: { event in output.yield(event) }
            )
            output.finish()
        }
    }

    func finishGracefully() async {
        player.cancel()
        source.finish()
        await worker.value
    }

    func cancelImmediately() async {
        player.cancel()
        worker.cancel()
        source.finish()
    }
}

private extension MacAudioInput {
    func hear(_ samples: [Float]) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let track = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for (index, sample) in samples.enumerated() { track[index] = sample }
        prepareForSpeech(buffer)
    }
}

extension DesktopAskTests {
    private struct Spoken {
        let words: String
        let isReady: @MainActor (DesktopAsk) -> Bool
    }

    @Test(
        "Speech becomes a review card in this time [measurement]",
        .enabled(if: liveFolder != nil)
    )
    func liveVoice() async throws {
        let folder = try URL(filePath: #require(liveFolder), directoryHint: .isDirectory)
        let model = OfflineSpeech(folder: folder)
        try await model.prepare()
        _ = try await model.recognize([Float](repeating: 0, count: 16000), language: "en")
        let mac = try makeMac()
        mac.turnAsk(true)
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100),
            FakePart(role: "AXTextField", title: "Quantity", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
        ])])
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let clock = SpokenClock()
        desktop.beginTalk(on: mac) { PacedSpeech(model: model, clock: clock, microphone: $0) }
        let reviewed: @MainActor (DesktopAsk) -> Bool = { $0.awaitsApproval }
        let requests = [
            Spoken(words: "Click Next Page", isReady: reviewed),
            Spoken(words: "No, Preview", isReady: reviewed),
            Spoken(words: "Next page", isReady: reviewed),
            Spoken(words: "Type three in quantity", isReady: { !$0.reviewedText.isEmpty }),
            Spoken(words: "Stop", isReady: { !$0.isBusy })
        ]
        var times: [Duration] = []
        for voice in ["Samantha", "Daniel"] {
            for request in requests {
                try await waitUntil { desktop.talk.ear.phase == .listening }
                let turns = desktop.talk.conversation.turns.count
                try await clock.play(Self.clip(request.words, voice: voice))
                let limit = ContinuousClock.now + .seconds(8)
                while ContinuousClock.now < limit {
                    if await clock.speechEnd != nil, desktop.phase != .looking, request.isReady(desktop),
                       request.words == "Stop" || desktop.talk.conversation.turns.count > turns { break }
                    try await Task.sleep(for: .milliseconds(4))
                }
                guard let end = await clock.speechEnd else {
                    print(
                        "MEASURE",
                        voice,
                        "|",
                        request.words,
                        "| no speech end |",
                        desktop.talk.ear.phase,
                        desktop.phase
                    )
                    continue
                }
                let time = end.duration(to: .now)
                let heard = desktop.talk.conversation.turns.last?.said ?? "-"
                print("MEASURE", voice, "|", request.words, "|", heard, "|", time, "|", request.isReady(desktop))
                if request.isReady(desktop) { times.append(time) }
                #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed }.isEmpty)
                if !desktop.talk.isOn {
                    desktop.beginTalk(on: mac) { PacedSpeech(model: model, clock: clock, microphone: $0) }
                }
            }
        }
        let sorted = times.sorted()
        try #require(!sorted.isEmpty)
        print("MEASURE median", sorted[sorted.count / 2], "slowest", sorted[sorted.count - 1], "of", sorted.count)
    }

    @Test(
        "Names in the window change what speech recognition hears [measurement]",
        .enabled(if: liveFolder != nil)
    )
    func liveNames() async throws {
        let folder = try URL(filePath: #require(liveFolder), directoryHint: .isDirectory)
        let model = OfflineSpeech(folder: folder)
        try await model.prepare()
        let names = [
            "Kerning", "Leading", "Gutter", "Reconcile", "Folio", "Bleed", "Dither", "Posterize", "Hue", "Vignette",
            "Quarter Note", "Timpani"
        ]
        var right = [0, 0]
        for voice in ["Samantha", "Daniel"] {
            for name in names {
                let clip = try Self.clip("Click \(name)", voice: voice)
                for (index, hints) in [[], names].enumerated() {
                    let heard = try await model.recognize(clip, language: "en", commands: hints)
                    let isRight = heard.lowercased().filter { $0.isLetter || $0 == " " } == "click \(name)".lowercased()
                    if isRight { right[index] += 1 } else { print("NAMES", voice, name, index, heard) }
                }
            }
        }
        for level in [Float(0), 0.002, 0.01] {
            let noise = (0 ..< 32000).map { level * sin(Float($0 * $0 % 7919)) }
            let heard = try await model.recognize(noise, language: "en", commands: names)
            print("NAMES noise", level, "|", heard, "|")
        }
        print("NAMES right without", right[0], "with", right[1], "of", names.count * 2)
    }

    @Test(
        "The downloaded model plans goals with several apps [measurement]",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_LIVE_COMMANDER"] != nil)
    )
    func liveDownloadedCommander() async {
        let model = LocalControlModel()
        let commander = ModelCommander { try await model.steps(for: $0, options: $1) }
        let apps = AppNames(["Notes", "Calendar", "Safari", "Mail", "Preview", "Finder"])
        let front = FrontPlace(name: "Letter", bundleID: "com.example.letter")
        let goals = [
            "I want my calendar next to my notes", "let me see mail over the whole screen",
            "bring up the calendar with this week", "what does the page in Safari say, read it",
            "have Preview big and then tell me what it says", "check whether new mail came in",
            "show the month in Calendar on the left side", "a new Finder window for my downloads",
            "make Safari dark", "move Notes to the other desktop and lock the Mac"
        ]
        var times: [Duration] = []
        for goal in goals {
            let order = Order(goal, front: front, apps: apps, skills: SkillBook(SkillBook.builtIn))
            let start = ContinuousClock.now
            let plan = await commander.plan(order)
            times.append(start.duration(to: .now))
            let steps = plan.calls?.map(\.title).joined(separator: ", ") ?? "-"
            print("LOCAL GOAL |", goal, "|", steps)
        }
        await model.unload()
        print("LOCAL GOALS median", times.sorted()[times.count / 2], "slowest", times.max() ?? .zero)
    }

    private static func clip(_ words: String, voice: String) throws -> [Float] {
        let file = FileManager.default.temporaryDirectory.appending(path: "vetro-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", file.path, "--data-format=LEF32@16000", words]
        try say.run()
        say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)
        ))
        try audio.read(into: buffer)
        let track = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: track, count: Int(buffer.frameLength)))
    }
}
