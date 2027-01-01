import AVFAudio
import CoreAudio
import Foundation

struct DictationMicrophone: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let device: AudioDeviceID
    var isPhone = false

    static func isPhone(_ transport: UInt32?) -> Bool {
        transport == kAudioDeviceTransportTypeContinuityCaptureWired
            || transport == kAudioDeviceTransportTypeContinuityCaptureWireless
    }

    static var available: [Self] {
        guard let devices = try? AudioHardwareSystem.shared.devices else { return [] }
        return devices.compactMap(Self.init)
    }

    static var automatic: Self? {
        (try? AudioHardwareSystem.shared.defaultInputDevice).flatMap(Self.init)
    }

    init(id: String, name: String, device: AudioDeviceID, isPhone: Bool = false) {
        (self.id, self.name, self.device, self.isPhone) = (id, name, device, isPhone)
    }

    private init?(_ source: AudioHardwareDevice) {
        guard let channels = try? source.inputStreamConfiguration, channels.contains(where: { $0.mNumberChannels > 0 }),
              let uid = try? source.uid, let name = try? source.name else { return nil }
        self.init(id: uid, name: name, device: source.id, isPhone: Self.isPhone(try? source.transportType))
    }
}

struct DesktopMicrophones: Sendable {
    enum Access: Sendable { case notAsked, allowed, refused }

    var access: @Sendable () -> Access
    var available: @Sendable () -> [DictationMicrophone]
    var automatic: @Sendable () -> DictationMicrophone?
    var changes: @Sendable () -> AsyncStream<Void>

    static let live = Self(
        access: {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: .allowed
            case .undetermined: .notAsked
            case .denied: .refused
            @unknown default: .refused
            }
        },
        available: { DictationMicrophone.available },
        automatic: { DictationMicrophone.automatic },
        changes: { MicrophoneChanges.stream() }
    )

    static let sample: Self = {
        let microphone = DictationMicrophone(id: "sample", name: "Sample Microphone", device: 0)
        return Self(
            access: { .allowed },
            available: { [microphone] },
            automatic: { microphone },
            changes: { AsyncStream { $0.finish() } }
        )
    }()
}

enum MicrophonePrompt: Equatable {
    static let longestClose = Duration.seconds(2)

    case none
    case open(by: Int32?)
    case closes(by: Int32, before: ContinuousClock.Instant)

    init(_ access: DesktopMicrophones.Access) {
        self = access == .notAsked ? .open(by: nil) : .none
    }

    var isOpen: Bool { if case .open = self { true } else { false } }

    func next(
        _ access: DesktopMicrophones.Access, shownBy process: Int32?, at now: ContinuousClock.Instant = .now
    ) -> Self {
        switch self {
        case .none: return .none
        case let .open(seen) where access == .notAsked: return .open(by: process ?? seen)
        case let .open(seen):
            guard let process, process == seen ?? process else { return .none }
            return .closes(by: process, before: now + Self.longestClose)
        case let .closes(own, limit): return process == own && now < limit ? self : .none
        }
    }
}

struct MicrophoneChoices: Equatable {
    struct Missing: Equatable {
        let id: String
        let name: String
        let isPhone: Bool

        var title: String { "\(isPhone ? "Your iPhone" : name) isn’t here now" }
    }

    let automaticDevice: DictationMicrophone?
    let mac: [DictationMicrophone]
    let phones: [DictationMicrophone]
    let missing: Missing?

    var automatic: String? { automaticDevice?.name }
    var isEmpty: Bool { mac.isEmpty && phones.isEmpty }
    var automaticTitle: String { automatic.map { "Automatic (\($0))" } ?? "Automatic" }

    init(_ available: [DictationMicrophone], automatic: DictationMicrophone?, chosen: Missing?) {
        automaticDevice = automatic
        mac = available.filter { !$0.isPhone }
        phones = available.filter(\.isPhone)
        missing = chosen.flatMap { choice in available.contains { $0.id == choice.id } ? nil : choice }
    }
}

extension DesktopPreferences {
    var microphoneChoices: MicrophoneChoices {
        let chosen = input.isEmpty ? nil : MicrophoneChoices.Missing(
            id: input, name: inputName.isEmpty ? "That microphone" : inputName, isPhone: inputIsPhone
        )
        return MicrophoneChoices(microphones.available(), automatic: microphones.automatic(), chosen: chosen)
    }

    func nameChosenMicrophone() {
        if !input.isEmpty, inputName.isEmpty { choose(microphone: input) }
    }

    func choose(microphone id: String) {
        let chosen = microphones.available().first { $0.id == id }
        guard id.isEmpty || chosen != nil else { return }
        (input, inputName, inputIsPhone) = (id, chosen?.name ?? "", chosen?.isPhone ?? false)
    }

    func use(_ shown: DictationMicrophone) -> Bool {
        let id = microphones.automatic()?.id == shown.id ? "" : shown.id
        choose(microphone: id)
        return input == id
    }
}

private final class MicrophoneChanges: @unchecked Sendable {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.microphones")
    private let listener: AudioObjectPropertyListenerBlock

    private init(_ changed: @escaping @Sendable () -> Void) {
        listener = { _, _ in changed() }
        for var address in Self.addresses {
            AudioObjectAddPropertyListenerBlock(Self.system, &address, queue, listener)
        }
    }

    private func stop() {
        for var address in Self.addresses {
            AudioObjectRemovePropertyListenerBlock(Self.system, &address, queue, listener)
        }
    }

    private static var addresses: [AudioObjectPropertyAddress] {
        [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map {
            AudioObjectPropertyAddress(
                mSelector: $0,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
        }
    }

    static func stream() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let changes = MicrophoneChanges { continuation.yield() }
            continuation.onTermination = { _ in changes.stop() }
        }
    }
}
