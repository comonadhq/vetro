enum HostErrorArea: Sendable {
    case hosting
    case tunnel
    case tailnet
    case session
}

struct HostErrorNotice: Equatable, Sendable {
    static let identityLoadFailure = HostErrorNotice(
        area: .hosting,
        message: "Failed to load persisted host identity from Keychain. Retry Start Hosting."
    )

    let area: HostErrorArea
    let message: String
}

extension HostSessionController {
    var lastErrorMessage: String? {
        lastError?.message
    }

    func errorMessage(in area: HostErrorArea) -> String? {
        lastError?.area == area ? lastError?.message : nil
    }

    func clearError(in area: HostErrorArea) {
        if lastError?.area == area {
            lastError = nil
        }
    }
}
