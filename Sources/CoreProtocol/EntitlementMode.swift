import Foundation

/// Compile-time billing policy controlled by `-DVETRO_DISABLE_BILLING` for self-builds.
public enum EntitlementMode: Equatable, Sendable {
    case storeKitManaged
    case selfBuilt

    public static var buildDefault: Self {
        #if VETRO_DISABLE_BILLING
            .selfBuilt
        #else
            .storeKitManaged
        #endif
    }

    public var requiresSubscriptionCheck: Bool {
        switch self {
        case .storeKitManaged:
            true
        case .selfBuilt:
            false
        }
    }
}
