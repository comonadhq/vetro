import Foundation

struct HostTailnetSettings {
    static let hasStoredSignInKey = "uk.co.comonad.vetro.host.tailnet.hasStoredSignIn"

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
}
