import CoreProtocol
import Foundation
import TransportCore
import UIKit

struct ClientTailnetSettings {
    static let remoteAccessOffKey = "uk.co.comonad.vetro.client.tailnet.remoteAccessOff"
    static let nodeNameKey = "uk.co.comonad.vetro.client.tailnet.nodeName"
    static let deviceNameKey = "uk.co.comonad.vetro.client.tailnet.deviceName"
    static let hasStoredSignInKey = "uk.co.comonad.vetro.client.tailnet.hasStoredSignIn"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isRemoteAccessOn: Bool {
        !defaults.bool(forKey: Self.remoteAccessOffKey)
    }

    func setRemoteAccessOn(_ isOn: Bool) {
        defaults.set(!isOn, forKey: Self.remoteAccessOffKey)
    }

    var nodeName: TailnetNodeName? {
        defaults.string(forKey: Self.nodeNameKey).flatMap { try? TailnetNodeName(validating: $0) }
    }

    func setNodeName(_ name: TailnetNodeName) {
        defaults.set(name.rawValue, forKey: Self.nodeNameKey)
    }

    var deviceName: String? {
        defaults.string(forKey: Self.deviceNameKey).map(Self.cutToProtocolNameLimit)
    }

    func setDeviceName(_ name: String) {
        defaults.set(name, forKey: Self.deviceNameKey)
    }

    var hasStoredSignIn: Bool {
        defaults.bool(forKey: Self.hasStoredSignInKey)
    }

    func setHasStoredSignIn(_ hasStoredSignIn: Bool) {
        defaults.set(hasStoredSignIn, forKey: Self.hasStoredSignInKey)
    }

    private static func cutToProtocolNameLimit(_ name: String) -> String {
        var cut = ""
        for character in name {
            guard cut.utf8.count + character.utf8.count <= ControlMessage.maxNameBytes else {
                break
            }
            cut.append(character)
        }
        return cut
    }

    @MainActor
    static func deviceModelName(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.model
    }
}
