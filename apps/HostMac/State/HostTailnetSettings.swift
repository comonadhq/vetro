import Foundation
import TransportCore

struct HostTailnetSettings {
    static let hasStoredSignInKey = "uk.co.comonad.vetro.host.tailnet.hasStoredSignIn"
    static let nodeNameKey = "uk.co.comonad.vetro.host.tailnet.nodeName"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasStoredSignIn: Bool {
        defaults.bool(forKey: Self.hasStoredSignInKey)
    }

    func setHasStoredSignIn(_ hasStoredSignIn: Bool) {
        defaults.set(hasStoredSignIn, forKey: Self.hasStoredSignInKey)
    }

    var nodeName: TailnetNodeName? {
        defaults.string(forKey: Self.nodeNameKey).flatMap { try? TailnetNodeName(validating: $0) }
    }

    func setNodeName(_ name: TailnetNodeName) {
        defaults.set(name.rawValue, forKey: Self.nodeNameKey)
    }
}
