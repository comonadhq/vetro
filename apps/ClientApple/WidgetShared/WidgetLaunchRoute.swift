import Foundation

enum OSSurfaceLaunchSource: Equatable, Sendable {
    case widgetURL
    case controlCenter
    case appIntent
    case start
    case alert
}

enum WidgetLaunchTarget: Equatable, Hashable, Sendable {
    case host(UUID)
    case group(UUID)
    case freeUpSpace(UUID)
}

enum WidgetLaunchError: Error, Equatable, Sendable {
    case unsupportedScheme(String?)
    case disallowedAction(String?)
    case unexpectedPathComponents
    case unexpectedQueryItems
    case unexpectedFragment
    case missingIdentifier
    case invalidIdentifier(String)
}

enum WidgetLaunchRoute {
    static let scheme = "vetro"
    static let connectAction = "connect"
    static let cleanAction = "clean"
    static let hostQueryName = "host"
    static let groupQueryName = "group"

    static func url(for target: WidgetLaunchTarget) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = connectAction
        switch target {
        case let .host(hostID):
            components.queryItems = [URLQueryItem(name: hostQueryName, value: hostID.uuidString.lowercased())]
        case let .group(groupID):
            components.queryItems = [URLQueryItem(name: groupQueryName, value: groupID.uuidString.lowercased())]
        case let .freeUpSpace(hostID):
            components.host = cleanAction
            components.queryItems = [URLQueryItem(name: hostQueryName, value: hostID.uuidString.lowercased())]
        }
        guard let built = components.url else {
            preconditionFailure("The vetro URL failed to construct")
        }
        return built
    }

    static func isPairingAddress(_ url: URL) -> Bool {
        url.scheme == scheme && url.host(percentEncoded: true) == "pair"
    }

    static func parseLaunchURL(_ rawString: String) throws(WidgetLaunchError) -> WidgetLaunchTarget {
        guard let url = URL(string: rawString) else {
            throw .invalidIdentifier(rawString)
        }
        return try parseLaunchURL(url)
    }

    static func parseLaunchURL(_ url: URL) throws(WidgetLaunchError) -> WidgetLaunchTarget {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw .invalidIdentifier(url.absoluteString)
        }
        guard components.scheme == scheme else {
            throw .unsupportedScheme(components.scheme)
        }
        guard components.user == nil,
              components.password == nil,
              components.port == nil,
              let rawAuthority = extractRawAuthority(from: url.absoluteString),
              !rawAuthority.contains("@"),
              !rawAuthority.contains(":")
        else {
            throw .unexpectedPathComponents
        }
        guard [connectAction, cleanAction].contains(rawAuthority), components.percentEncodedHost == rawAuthority else {
            throw .disallowedAction(rawAuthority)
        }
        guard components.path.isEmpty else {
            throw .unexpectedPathComponents
        }
        guard components.fragment == nil else {
            throw .unexpectedFragment
        }
        let target = try parseQueryTarget(components.percentEncodedQueryItems)
        guard rawAuthority == cleanAction else {
            return target
        }
        guard case let .host(hostID) = target else {
            throw .unexpectedQueryItems
        }
        return .freeUpSpace(hostID)
    }

    private static func extractRawAuthority(from rawURL: String) -> String? {
        let prefix = "\(scheme)://"
        guard rawURL.hasPrefix(prefix) else {
            return nil
        }
        let remainder = rawURL.dropFirst(prefix.count)
        let endIndex = remainder.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? remainder.endIndex
        return String(remainder[..<endIndex])
    }

    private static func parseQueryTarget(
        _ queryItems: [URLQueryItem]?
    ) throws(WidgetLaunchError) -> WidgetLaunchTarget {
        guard let queryItems, !queryItems.isEmpty else {
            throw .missingIdentifier
        }
        guard queryItems.count == 1, let item = queryItems.first else {
            throw .unexpectedQueryItems
        }
        guard let rawValue = item.value, !rawValue.isEmpty else {
            throw .missingIdentifier
        }
        guard let parsedID = parseStrictUUID(rawValue) else {
            throw .invalidIdentifier(rawValue)
        }
        switch item.name {
        case hostQueryName:
            return .host(parsedID)
        case groupQueryName:
            return .group(parsedID)
        default:
            throw .unexpectedQueryItems
        }
    }

    private static func parseStrictUUID(_ rawValue: String) -> UUID? {
        guard rawValue.count == 36 else {
            return nil
        }
        let hyphenOffsets: Set = [8, 13, 18, 23]
        for (offset, scalar) in rawValue.unicodeScalars.enumerated() {
            if hyphenOffsets.contains(offset) {
                guard scalar == "-" else {
                    return nil
                }
            } else {
                guard isASCIIHexDigit(scalar) else {
                    return nil
                }
            }
        }
        return UUID(uuidString: rawValue)
    }

    private static func isASCIIHexDigit(_ scalar: UnicodeScalar) -> Bool {
        let value = scalar.value
        return (0x30 ... 0x39).contains(value)
            || (0x41 ... 0x46).contains(value)
            || (0x61 ... 0x66).contains(value)
    }
}
