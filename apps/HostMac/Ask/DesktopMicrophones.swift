import AVFAudio
import CoreAudio
import Foundation

struct DictationMicrophone: Equatable, Identifiable, Sendable {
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

struct DesktopMicrophones: Sendable {
    enum Access: Sendable { case notAsked, allowed, refused }

    var access: @Sendable () -> Access
    var available: @Sendable () -> [DictationMicrophone]

    static let live = Self(
        access: {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: .allowed
            case .undetermined: .notAsked
            case .denied: .refused
            @unknown default: .refused
            }
        },
        available: { DictationMicrophone.available }
    )

    static let sample = Self(
        access: { .allowed },
        available: { [DictationMicrophone(id: "sample", name: "Sample Microphone", device: 0)] }
    )
}
