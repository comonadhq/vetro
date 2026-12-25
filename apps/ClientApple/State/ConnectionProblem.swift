import Foundation
import NetworkAdapters
import TransportCore

enum ControlRefusal {
    static let text: LocalizedStringResource = """
    The Mac does not let this device control it. In Vetro on the Mac, turn off View-Only and allow Accessibility.
    """
}

enum ConnectionProblem {
    static let network: LocalizedStringResource = "The connection failed. Check the network, then try again."
    static let tailscaleOutOfReach: LocalizedStringResource =
        "Tailscale does not reach this Mac now. Open Settings, then Tailscale."
    static let noAddress: LocalizedStringResource = "This Mac has no saved address. Pair it again."

    static func text(of error: any Error) -> LocalizedStringResource {
        switch error {
        case let error as ClientPairingError: error.userMessage
        case let error as NetworkAdapterError: ConnectionCheckEngine.status(of: error).localizedDetail ?? network
        default: network
        }
    }

    static func keeps(
        _ error: (any Error)?,
        after untriedRoute: TransportRoute,
        hasTailscaleSignIn: Bool
    ) -> Bool {
        guard let error else {
            return false
        }
        if case .tailnet = untriedRoute, !hasTailscaleSignIn {
            return true
        }
        return (error as? NetworkAdapterError)?.isAddressReachabilityFailure == false
    }

    static func reason(_ error: any Error, at route: TransportRoute, after earlier: (any Error)?) -> any Error {
        guard let earlier, route.isLocalNetwork else {
            return error
        }
        return strength(of: error) > strength(of: earlier) ? error : earlier
    }

    private static func strength(of error: any Error) -> Int {
        guard let error = error as? NetworkAdapterError, !error.isAddressReachabilityFailure else {
            return 0
        }
        return error.isDecisionOfTheHost ? 2 : 1
    }

    static func noAnswer(at route: TransportRoute) -> LocalizedStringResource {
        switch route {
        case .tailnet:
            tailscaleOutOfReach
        case let .localNetwork(host, _):
            "No Mac answers at \(host). Make sure that the Mac is awake and on the same network."
        case let .cloudflareNamedTunnel(hostname), let .cloudflareQuickTunnel(hostname):
            "No Mac answers at \(hostname). Check the address."
        }
    }
}

enum SavedDataProblem {
    static let ofThisDevice: LocalizedStringResource =
        "This device could not read its saved data. Unlock it, then try again."

    static func ofMacs(_ error: any Error) -> LocalizedStringResource {
        isOfNewerVersion(error)
            ? "This version of Vetro cannot read the Macs that are saved here. Update Vetro, then open it again."
            : "This device could not read your Macs. Unlock it, then open Vetro again."
    }

    static func ofGroups(_ error: any Error) -> LocalizedStringResource {
        isOfNewerVersion(error)
            ? "This version of Vetro cannot read the groups that are saved here. Update Vetro, then open it again."
            : "This device could not read your groups. Unlock it, then open Vetro again."
    }

    private static func isOfNewerVersion(_ error: any Error) -> Bool {
        if case .decodingFailed = error as? ClientKeychainError { true } else { false }
    }
}
