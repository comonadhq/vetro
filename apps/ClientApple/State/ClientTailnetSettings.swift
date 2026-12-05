import CoreProtocol
import Foundation
import TransportCore
import UIKit

struct ClientTailnetSettings {
    static let remoteAccessOffKey = "uk.co.comonad.vetro.client.tailnet.remoteAccessOff"
    static let nodeNameKey = "uk.co.comonad.vetro.client.tailnet.nodeName"
    static let deviceNameKey = "uk.co.comonad.vetro.client.tailnet.deviceName"
    static let hasStoredSignInKey = "uk.co.comonad.vetro.client.tailnet.hasStoredSignIn"
    static let isApprovalPendingKey = "uk.co.comonad.vetro.client.tailnet.isApprovalPending"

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

    var isApprovalPending: Bool {
        defaults.bool(forKey: Self.isApprovalPendingKey)
    }

    func setApprovalPending(_ isApprovalPending: Bool) {
        defaults.set(isApprovalPending, forKey: Self.isApprovalPendingKey)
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
        let identifier = environment["SIMULATOR_MODEL_IDENTIFIER"] ?? hardwareModelIdentifier()
        return identifier.flatMap { iPhoneModelNames[$0] } ?? UIDevice.current.model
    }

    private static func hardwareModelIdentifier() -> String? {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { bytes in
            String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
        }
    }

    private static let iPhoneModelNames: [String: String] = [
        "iPhone12,1": "iPhone 11",
        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE (2nd generation)",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd generation)",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro",
        "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17",
        "iPhone18,4": "iPhone Air",
        "iPhone18,5": "iPhone 17e",
        "iPhone19,2": "iPhone 18 Pro",
        "iPhone19,3": "iPhone 18 Pro Max",
        "iPhone19,4": "iPhone Duo"
    ]
}
