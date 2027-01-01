import NetworkAdapters
import OSLog

enum HostErrorArea: Sendable {
    case hosting
    case tunnel
    case tailnet
    case devices
    case session
}

enum HostKeychainProblem: String, CaseIterable, Sendable {
    case ownKey = "Vetro can’t read its key in the Keychain."
    case devices = "Vetro can’t read its devices in the Keychain."
    case savedPassword = "This Mac couldn’t save the password."
    case passwordLeft = "Unlock With iPhone is off, but its password is still in the Keychain."
    case protection = "This Mac couldn’t save the protection."
    case signInLeft = "This Mac couldn’t delete the Cloudflare sign-in."
    case tunnel = "This Mac couldn’t save the tunnel."
    case deviceLeft = "This Mac couldn’t remove the device."

    var message: String {
        rawValue + " Restart this Mac and sign in, then try again."
    }
}

struct HostErrorNotice: Equatable, Sendable {
    static let identityLoadFailure = HostErrorNotice(
        area: .hosting,
        message: HostKeychainProblem.ownKey.message
    )

    static let savedByANewerVersion = HostErrorNotice(
        area: .hosting,
        message: "A newer Vetro saved the keys and devices of this Mac. Update Vetro for Mac, then open it again."
    )

    static let keyIsMissing = HostErrorNotice(
        area: .hosting,
        message: "The Keychain of this Mac doesn’t have the key of Vetro now. Restart this Mac and sign in. "
            + "If this text stays, click Start Again. Each device must then pair again."
    )

    static func keyFailure(_ cause: NetworkAdapterError) -> HostErrorNotice {
        switch cause {
        case SystemKeychainRecordBackend.savedByANewerVersion: savedByANewerVersion
        case HostIdentityStore.keyIsMissing: keyIsMissing
        default: identityLoadFailure
        }
    }

    static func startFailure(_ cause: any Error) -> HostErrorNotice {
        if cause as? NetworkAdapterError == SystemKeychainRecordBackend.savedByANewerVersion {
            return savedByANewerVersion
        }
        return HostErrorNotice(
            area: .hosting,
            message: "Vetro couldn’t start sharing. Wait 10 seconds, and Vetro tries again.",
            cause: cause
        )
    }

    static let careLogFailure = HostErrorNotice(
        area: .session,
        message: "Vetro couldn’t write its log of removed files. Free some disk space on this Mac."
    )

    static let pointerChangeRefused = HostErrorNotice(
        area: .session,
        message: "This Mac couldn’t change the pointer in the picture. Choose a display on the phone."
    )

    static func cloudflareStop(hadTypedToken: Bool, status: Int32) -> HostErrorNotice {
        let cause = NetworkAdapterError.cloudflaredUnavailable("exit status \(status)")
        return hadTypedToken
            ? HostErrorNotice(
                area: .tunnel,
                message: "The Cloudflare tunnel stopped. Check the Tunnel Token, then start it again.",
                cause: cause
            )
            : HostErrorNotice(area: .tunnel, message: "The Cloudflare tunnel stopped. Start it again.", cause: cause)
    }

    static func cloudflareStartFailure(_ cause: any Error) -> HostErrorNotice {
        switch cause as? NetworkAdapterError {
        case .peerPersistenceFailed:
            HostErrorNotice(area: .tunnel, message: HostKeychainProblem.tunnel.message, cause: cause)
        case .listenerFailed:
            HostErrorNotice(
                area: .tunnel,
                message: "Another app uses the port of the tunnel. Quit that app, then try again.",
                cause: cause
            )
        default:
            HostErrorNotice(
                area: .tunnel,
                message: "Cloudflare didn’t start. Check the network, then try again.",
                cause: cause
            )
        }
    }

    let area: HostErrorArea
    let message: String

    init(area: HostErrorArea, message: String) {
        self.area = area
        self.message = message
    }

    init(area: HostErrorArea, message: String, cause: any Error) {
        self.init(area: area, message: message)
        Self.log.error("\(String(describing: cause))")
    }

    private static let log = Logger(subsystem: "uk.co.comonad.vetro.host", category: "errors")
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
