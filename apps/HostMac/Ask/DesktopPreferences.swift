import AppKit
import AudioToolbox
import AVFAudio
import CoreAudio
import Observation
import Synchronization

@MainActor
@Observable
final class DesktopPreferences {
    enum Pointer: String, CaseIterable { case outline, glow, tag }
    enum Tint: String, CaseIterable { case blue, violet }
    enum Approval: String, CaseIterable {
        case every, destructive

        var title: String {
            switch self {
            case .every: "Every step"
            case .destructive: "Destructive steps only"
            }
        }

        var promise: String {
            switch self {
            case .every: "You approve each step."
            case .destructive: "Vetro asks before destructive steps."
            }
        }
    }

    enum Listening: String, CaseIterable {
        case conversation, tap, hold, pause, wake, continuous

        var title: String {
            switch self {
            case .conversation: "Have a conversation"
            case .tap: "Start and stop manually"
            case .hold: "Hold to talk"
            case .pause: "Stop after a pause"
            case .wake: "Wait for “Hey Vetro”"
            case .continuous: "Listen until stopped"
            }
        }
    }

    private let defaults: UserDefaults?
    private static let prefix = "uk.co.comonad.vetro.host.desktop."
    var language: String { didSet { save(language, "language") } }
    var voice: String { didSet { save(voice, "voice") } }
    var speed: Double { didSet { save(speed, "speed") } }
    var input: String { didSet { save(input, "input") } }
    var echo: Bool { didSet { save(echo, "echo") } }
    var listening: Listening { didSet { save(listening.rawValue, "listening") } }
    var hearNames: Bool { didSet { save(hearNames, "hearNames") } }
    var approval: Approval { didSet { save(approval.rawValue, "approval") } }
    var pointer: Pointer { didSet { save(pointer.rawValue, "pointer") } }
    var tint: Tint { didSet { save(tint.rawValue, "tint") } }
    var thickness: Double { didSet { save(thickness, "thickness") } }
    var pointing: Bool { didSet { save(pointing, "pointing") } }
    enum IdleBar: String, CaseIterable { case open, fold, hide }
    var idleBar: IdleBar { didSet { save(idleBar.rawValue, "idleBar") } }
    var glide: Bool { didSet { save(glide, "glide") } }
    var guided: [String: String] { didSet { save(guided, "guided") } }
    var blocked: [String: String] { didSet { save(blocked, "blocked") } }
    var spokenNames: [String: String] { didSet { save(spokenNames, "spokenNames") } }
    var previewSpeech: Bool { didSet { save(previewSpeech, "previewSpeech") } }
    var speakReplies: Bool { didSet { save(speakReplies, "speakReplies") } }
    var continuePlan: Bool { didSet { save(continuePlan, "continue") } }
    let speech: DesktopSpeech
    let activity: DesktopActivity
    var recordTimings: Bool {
        didSet {
            save(recordTimings, "timings")
            if !recordTimings { timings = [] }
        }
    }

    private(set) var timings: [Int] = []
    var advanced: Bool { didSet { save(advanced, "advanced") } }
    var locale: Locale { language.isEmpty ? .current : Locale(identifier: language) }

    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        let base = Self.prefix
        func key(_ name: String) -> String { defaults?.string(forKey: base + name) ?? "" }
        speech = DesktopSpeech(defaults)
        activity = DesktopActivity(defaults)
        idleBar = IdleBar(rawValue: key("idleBar")) ?? .open
        language = key("language")
        voice = key("voice")
        input = key("input")
        echo = defaults?.bool(forKey: base + "echo") ?? false
        listening = Listening(rawValue: key("listening")) ?? .conversation
        hearNames = defaults?.bool(forKey: base + "hearNames") ?? false
        approval = Approval(rawValue: key("approval")) ?? .every
        speed = min(1.5, max(0.6, defaults?.object(forKey: base + "speed") as? Double ?? 1))
        pointer = Pointer(rawValue: key("pointer")) ?? .outline
        tint = Tint(rawValue: key("tint")) ?? .blue
        thickness = min(6, max(2, defaults?.object(forKey: base + "thickness") as? Double ?? 3))
        pointing = defaults?.bool(forKey: base + "pointing") ?? false
        glide = defaults?.object(forKey: base + "glide") as? Bool ?? true
        guided = defaults?.dictionary(forKey: base + "guided") as? [String: String] ?? [:]
        blocked = defaults?.dictionary(forKey: base + "blocked") as? [String: String] ?? [:]
        let savedNames = defaults?.dictionary(forKey: base + "spokenNames") as? [String: String] ?? [:]
        spokenNames = savedNames.count <= 30 ? savedNames.filter {
            Self.validName($0.key) && Self.validName($0.value)
        } : [:]
        previewSpeech = defaults?.bool(forKey: base + "previewSpeech") ?? false
        speakReplies = defaults?.bool(forKey: base + "speakReplies") ?? false
        continuePlan = defaults?.bool(forKey: base + "continue") ?? false
        recordTimings = defaults?.bool(forKey: base + "timings") ?? false
        advanced = defaults?.bool(forKey: base + "advanced") ?? false
    }

    func record(_ duration: Duration) {
        guard recordTimings, duration >= .zero, duration < .seconds(120) else { return }
        timings = Array(timings.suffix(19)) + [Int((duration / .milliseconds(1)).rounded())]
    }

    var median: Int? {
        guard !timings.isEmpty else { return nil }
        let values = timings.sorted()
        return (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
    }

    func clearTimings() { timings = [] }

    private func save(_ value: Any, _ name: String) { defaults?.set(value, forKey: Self.prefix + name) }

    func guideOnly(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        return guided[identifier] != nil
    }

    func permits(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        return blocked[identifier] == nil
    }

    var makeVoice: (String, Float, Locale) -> any AnswerSpeech = { MacAnswerSpeech(voice: $0, speed: $1, locale: $2) }

    func synthesizer() -> any AnswerSpeech {
        makeVoice(voice, Float(speed), locale)
    }
}

struct DictationMicrophone: Identifiable, Sendable {
    let id: String
    let name: String
    let device: AudioDeviceID
    var isPhone = false

    var title: String { isPhone ? "\(name) · iPhone microphone" : name }

    static func isPhone(_ transport: UInt32?) -> Bool {
        transport == kAudioDeviceTransportTypeContinuityCaptureWired
            || transport == kAudioDeviceTransportTypeContinuityCaptureWireless
    }

    static var available: [Self] {
        guard let devices = try? AudioHardwareSystem.shared.devices else { return [] }
        return devices.compactMap { device in
            guard let channels = try? device.inputStreamConfiguration,
                  channels.contains(where: { $0.mNumberChannels > 0 }),
                  let uid = try? device.uid, let name = try? device.name else { return nil }
            return Self(id: uid, name: name, device: device.id, isPhone: isPhone(try? device.transportType))
        }
    }
}

final class MacAudioInput: Sendable {
    enum Health: Equatable, Sendable {
        case active
        case quietRoom
        case silentHardware(device: String)
        case disconnected(device: String)
    }

    let uid: String
    let echo: Bool
    let hints: [String]
    let names: [String]
    let name: String
    let captureAudio: Bool
    private struct Signal {
        var channel = 0
        var level = 0.0
        var silence = 0.0
        var floor = 0.001
        var quiet: Double?
        var configuredAt: ContinuousClock.Instant?
        var lastFrameAt: ContinuousClock.Instant?
        var recentSamples: [Float] = []
        var sampleRate: Double = 0
    }

    private let signal = Mutex(Signal())
    var level: Double { signal.withLock { $0.level } }
    var quiet: Duration? { signal.withLock { $0.quiet }.map { .seconds($0) } }

    var health: Health { health(at: .now) }

    func health(at now: ContinuousClock.Instant) -> Health {
        signal.withLock { state in
            if let last = state.lastFrameAt, last.duration(to: now) >= .seconds(3) {
                return .disconnected(device: name)
            }
            if state.lastFrameAt == nil, let started = state.configuredAt, started.duration(to: now) >= .seconds(3) {
                return .disconnected(device: name)
            }
            if state.silence >= 3 { return .silentHardware(device: name) }
            if let quiet = state.quiet, quiet >= 0.4 { return .quietRoom }
            return .active
        }
    }

    var isSilent: Bool {
        switch health {
        case .silentHardware, .disconnected: true
        case .active, .quietRoom: false
        }
    }

    var silentMessage: String? {
        switch health {
        case let .silentHardware(device):
            "No signal from \(device). Check mute and System Settings → Sound → Input."
        case let .disconnected(device):
            "\(device) stopped sending audio. Check System Settings → Sound → Input."
        case .active, .quietRoom:
            nil
        }
    }

    init(uid: String, echo: Bool, hints: [String] = [], names: [String] = [], captureAudio: Bool = false) {
        name = uid.isEmpty ? "System input" :
            DictationMicrophone.available.first(where: { $0.id == uid })?.name ?? "Selected microphone"
        self.hints = hints + names
        self.names = names
        self.uid = uid
        self.echo = echo
        self.captureAudio = captureAudio
    }

    func snapshotSpeechSamples() -> (samples: [Float], sampleRate: Double) {
        signal.withLock { ($0.recentSamples, $0.sampleRate) }
    }

    func clearSpeechSamples() {
        signal.withLock {
            if !$0.recentSamples.isEmpty {
                for idx in $0.recentSamples.indices { $0.recentSamples[idx] = 0 }
                $0.recentSamples.removeAll(keepingCapacity: false)
            }
            $0.sampleRate = 0
        }
    }

    func markStarted(at now: ContinuousClock.Instant = .now) {
        signal.withLock {
            $0 = Signal(configuredAt: now)
        }
    }

    func configure(_ node: AVAudioInputNode) throws {
        markStarted()
        if echo { try node.setVoiceProcessingEnabled(true) }
        guard !uid.isEmpty else { return }
        guard let device = DictationMicrophone.available.first(where: { $0.id == uid }) else {
            throw DictationBackendError.audioEngineFailed("Microphone disconnected")
        }
        var identifier = device.device
        let status = node.withAudioUnit { unit -> OSStatus in
            guard let unit else { return kAudio_ParamError }
            return AudioUnitSetProperty(
                unit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &identifier,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }
        guard status == noErr else { throw DictationBackendError.audioEngineFailed("Cannot select microphone") }
    }

    func prepareForSpeech(_ buffer: AVAudioPCMBuffer) {
        prepareForSpeech(buffer, at: .now)
    }

    func prepareForSpeech(_ buffer: AVAudioPCMBuffer, at now: ContinuousClock.Instant) {
        guard let samples = buffer.floatChannelData, buffer.frameLength > 0, buffer.stride > 0 else { return }
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        let step = buffer.stride
        let previous = signal.withLock { $0.channel }
        var chosen = 0
        var strongest: Float = -1
        var peak: Float = 0
        for channel in 0 ..< channels {
            let track = samples[channel]
            var total: Float = 0
            var squares: Float = 0
            var largest: Float = 0
            for frame in 0 ..< frames {
                let index = frame * step
                if !track[index].isFinite { track[index] = 0 }
                let value = track[index]
                largest = max(largest, abs(value))
                total += value
                squares += value * value
            }
            let energy = max(0, squares - total * total / Float(frames))
            let score = channel == previous ? energy * 1.5 : energy
            if score > strongest {
                strongest = score
                chosen = channel
                peak = largest
            }
        }
        let duration = Double(frames) / max(1, buffer.format.sampleRate)
        let captured: [Float] = captureAudio ? (0 ..< frames).map { samples[chosen][$0 * step] } : []
        recordSpeechSignal(SpeechSignalSample(
            now: now,
            chosen: chosen,
            loudness: Double((max(0, strongest) / Float(frames)).squareRoot()),
            peak: peak,
            duration: duration,
            sampleRate: buffer.format.sampleRate,
            captured: captured
        ))
        for channel in 0 ..< channels where channel != chosen {
            for frame in 0 ..< frames {
                samples[channel][frame * step] = samples[chosen][frame * step]
            }
        }
    }

    private struct SpeechSignalSample {
        let now: ContinuousClock.Instant
        let chosen: Int
        let loudness: Double
        let peak: Float
        let duration: Double
        let sampleRate: Double
        let captured: [Float]
    }

    private func recordSpeechSignal(_ sample: SpeechSignalSample) {
        let maxStored = Int(max(1, sample.sampleRate) * 3)
        signal.withLock {
            $0.lastFrameAt = sample.now
            $0.silence = sample.peak == 0 ? $0.silence + sample.duration : 0
            $0.channel = sample.chosen
            let isVoice = sample.loudness > max(0.004, $0.floor * 3)
            if !isVoice { $0.floor = min(0.012, $0.floor * 0.94 + sample.loudness * 0.06) }
            let previousQuiet = $0.quiet ?? 0
            if isVoice, previousQuiet >= 0.8 { $0.recentSamples.removeAll(keepingCapacity: true) }
            $0.quiet = isVoice ? 0 : previousQuiet + sample.duration
            $0.level = max($0.level * 0.73, min(1, Double(sample.peak).squareRoot() * 1.5))
            if captureAudio, !sample.captured.isEmpty,
               isVoice || (!$0.recentSamples.isEmpty && ($0.quiet ?? .infinity) <= 0.25) {
                $0.sampleRate = sample.sampleRate
                $0.recentSamples.append(contentsOf: sample.captured)
                if $0.recentSamples.count > maxStored {
                    $0.recentSamples.removeFirst($0.recentSamples.count - maxStored)
                }
            }
        }
    }
}

@MainActor
@Observable
final class DesktopActivity {
    enum Kind: String, Codable {
        case control = "Control", text = "Text insertion", menu = "Menu", app = "App switch"
        case scroll = "Scroll", browser = "Website", window = "Window placement", restore = "Restore"
        case files = "Organize files", drawing = "Stroke", tool = "Tool access", focus = "Window switch"
    }

    enum Result: String, Codable {
        case sent = "Sent", confirmed = "Confirmed", check = "Check the app", stopped = "Stopped"
    }

    struct Item: Codable, Identifiable {
        let id: UUID
        let date: Date
        let kind: Kind
        let result: Result
    }

    private let defaults: UserDefaults?
    private static let key = "uk.co.comonad.vetro.host.desktop.activity"
    private(set) var days = 0
    private(set) var items: [Item] = []

    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        let days = defaults?.integer(forKey: Self.key + ".days") ?? 0
        if days > 0, let data = defaults?.data(forKey: Self.key) {
            items = (try? JSONDecoder().decode([Item].self, from: data)) ?? []
        }
        retain(days: days)
    }

    func record(_ kind: Kind, _ result: Result, at date: Date = .now) {
        guard days > 0 else { return }
        items.insert(Item(id: UUID(), date: date, kind: kind, result: result), at: 0)
        prune()
    }

    func retain(days proposed: Int) {
        days = [1, 7, 30].contains(proposed) ? proposed : 0
        defaults?.set(days, forKey: Self.key + ".days")
        prune()
    }

    func clear() {
        items = []
        defaults?.removeObject(forKey: Self.key)
    }

    func prune() {
        guard days > 0 else { return clear() }
        let cutoff = Date.now.addingTimeInterval(-86400 * Double(days))
        items = Array(items.filter { $0.date > cutoff && $0.date <= .now }.prefix(100))
        if let defaults, let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: Self.key) }
    }
}

extension DesktopPreferences {
    static func validName(_ value: String) -> Bool {
        guard value.count <= 60, value.first?.isWhitespace == false, value.last?.isWhitespace == false,
              value.contains(where: \.isLetter),
              value.allSatisfy({ $0.isLetter || $0.isNumber || " -+’'".contains($0) }) else { return false }
        let words = value.lowercased().split(separator: " ")
        return !words.contains { ["and", "then", "actually", "instead"].contains($0) }
    }

    func correcting(_ draft: String) -> String {
        let command = /^(open|launch|switch to|click|press|show me|highlight|choose|menu) (.+?)[.!?]*$/
        guard let match = draft.wholeMatch(of: command.ignoresCase()),
              let name = spokenNames[match.2.lowercased()], Self.validName(name) else { return draft }
        return String(match.1) + " " + name
    }
}
