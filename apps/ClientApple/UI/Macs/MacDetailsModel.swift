import Foundation
import TransportCore

extension MacDeviceKind {
    static let storagePrefix = "uk.co.comonad.vetro.client.macKind."

    static func inferred(from hostName: String) -> Self {
        let lower = hostName.lowercased()
        if lower.contains("macbook") || lower.contains("laptop") || lower.contains("air") {
            return .laptop
        }
        if lower.contains("mini") {
            return .mini
        }
        if lower.contains("studio") {
            return .studio
        }
        return .desktop
    }

    static func resolve(
        for host: PairedHostRecord,
        defaults: UserDefaults = .standard
    ) -> Self {
        saved(for: host, defaults: defaults) ?? inferred(from: host.hostName)
    }

    static func saved(for host: PairedHostRecord, defaults: UserDefaults = .standard) -> Self? {
        defaults.string(forKey: storagePrefix + host.publicKeyHex).flatMap(Self.init(rawValue:))
    }

    static func save(
        _ kind: Self,
        for host: PairedHostRecord,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(kind.rawValue, forKey: storagePrefix + host.publicKeyHex)
    }

    static func forget(_ host: PairedHostRecord, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storagePrefix + host.publicKeyHex)
    }
}

struct MacRemovalConfirmationState: Equatable, Sendable {
    private(set) var pendingHost: PairedHostRecord?

    mutating func requestRemoval(of host: PairedHostRecord) {
        pendingHost = host
    }

    mutating func cancel() {
        pendingHost = nil
    }

    mutating func takePendingHost() -> PairedHostRecord? {
        guard let host = pendingHost else {
            return nil
        }
        pendingHost = nil
        return host
    }
}

extension TransportRoute {
    var shownAddress: String {
        switch self {
        case let .localNetwork(host, port): "\(host):\(port)"
        case let .tailnet(route): route.magicDNSName
        case let .cloudflareNamedTunnel(hostname): hostname
        case let .cloudflareQuickTunnel(url): url
        }
    }
}
