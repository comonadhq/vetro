import Foundation

struct HostReleaseVersion: Equatable, Sendable {
    let marketingVersion: String
    let buildNumber: String

    var isPrerelease: Bool {
        marketingVersion.contains("-")
    }

    var displayString: String {
        "v\(marketingVersion) (\(buildNumber))"
    }

    static func from(infoDictionary: [String: Any]?) -> HostReleaseVersion {
        let marketing = (infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let build = (infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return HostReleaseVersion(
            marketingVersion: (marketing?.isEmpty == false ? marketing : nil) ?? "0.1.0",
            buildNumber: (build?.isEmpty == false ? build : nil) ?? "1"
        )
    }
}

enum HostUpdateChannel: String, Equatable, Sendable {
    case stable
    case beta

    var allowedSparkleChannels: Set<String> {
        switch self {
        case .stable:
            []
        case .beta:
            ["beta"]
        }
    }
}

enum HostUpdateConfigurationIssue: Equatable, Sendable {
    case missingFeedURL
    case insecureFeedURL
    case missingPublicKey
    case invalidPublicKey

    var summaryMessage: String {
        switch self {
        case .missingFeedURL:
            "Updates inactive: no feed URL configured."
        case .insecureFeedURL:
            "Updates inactive: feed URL requires HTTPS."
        case .missingPublicKey:
            "Updates inactive in unsigned or self-built Host."
        case .invalidPublicKey:
            "Updates inactive: invalid Ed25519 update key."
        }
    }
}

enum HostUpdateAvailability: Equatable, Sendable {
    case disabledForTests
    case unconfigured(HostUpdateConfigurationIssue)
    case ready(feedURL: URL, publicEDKeyBase64: String)

    var isReady: Bool {
        if case .ready = self {
            return true
        }
        return false
    }
}

enum HostUpdatePolicy {
    static let ed25519PublicKeyByteCount = 32

    static func parseUpdateConfiguration(
        infoDictionary: [String: Any]?,
        isRunningUnderTests: Bool
    ) -> HostUpdateAvailability {
        if isRunningUnderTests {
            return .disabledForTests
        }

        let rawFeed = (infoDictionary?["SUFeedURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawFeed.isEmpty else {
            return .unconfigured(.missingFeedURL)
        }
        guard let feedURL = URL(string: rawFeed),
              feedURL.scheme?.lowercased() == "https",
              let host = feedURL.host,
              !host.isEmpty
        else {
            return .unconfigured(.insecureFeedURL)
        }

        let rawKey = (infoDictionary?["SUPublicEDKey"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawKey.isEmpty else {
            return .unconfigured(.missingPublicKey)
        }
        guard let decodedKey = Data(base64Encoded: rawKey),
              decodedKey.count == ed25519PublicKeyByteCount
        else {
            return .unconfigured(.invalidPublicKey)
        }

        return .ready(feedURL: feedURL, publicEDKeyBase64: rawKey)
    }
}
