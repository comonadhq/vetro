import CryptoNoise
import Foundation
import Network
import TransportCore

public struct BonjourHostAdvertisement: Equatable, Sendable {
    public static let serviceType = "_vetro._udp"
    public static let protocolVersion = "1"

    public let hostName: String
    public let hostPublicKeyFingerprint: String
    public let port: UInt16

    public init(hostName: String, hostPublicKey: NoisePublicKey, port: UInt16) {
        self.hostName = hostName
        hostPublicKeyFingerprint = String(hostPublicKey.hexString.prefix(16))
        self.port = port
    }

    public init(hostName: String, hostPublicKeyFingerprint: String, port: UInt16) {
        self.hostName = hostName
        self.hostPublicKeyFingerprint = hostPublicKeyFingerprint
        self.port = port
    }

    public func makeTXTRecord() -> NWTXTRecord {
        var record = NWTXTRecord()
        record["v"] = Self.protocolVersion
        record["fp"] = hostPublicKeyFingerprint
        record["p"] = String(port)
        return record
    }

    public static func parse(serviceName: String, txtRecord: NWTXTRecord) -> Self? {
        guard txtRecord["v"] == protocolVersion,
              let fingerprint = txtRecord["fp"],
              !fingerprint.isEmpty,
              let portString = txtRecord["p"],
              let port = UInt16(portString),
              port > 0
        else {
            return nil
        }
        return Self(hostName: serviceName, hostPublicKeyFingerprint: fingerprint, port: port)
    }
}

public struct DiscoveredLocalHost: Equatable, Hashable, Sendable {
    public let serviceName: String
    public let domain: String
    public let hostPublicKeyFingerprint: String
    public let port: UInt16
    public let endpoint: NWEndpoint

    public var route: TransportRoute {
        .localNetwork(host: serviceName, port: port)
    }

    public init(
        serviceName: String,
        domain: String,
        hostPublicKeyFingerprint: String,
        port: UInt16,
        endpoint: NWEndpoint
    ) {
        self.serviceName = serviceName
        self.domain = domain
        self.hostPublicKeyFingerprint = hostPublicKeyFingerprint
        self.port = port
        self.endpoint = endpoint
    }

    public static func from(endpoint: NWEndpoint, txtRecord: NWTXTRecord) -> Self? {
        guard case let .service(name, _, domain, _) = endpoint,
              let parsed = BonjourHostAdvertisement.parse(serviceName: name, txtRecord: txtRecord)
        else {
            return nil
        }
        return Self(
            serviceName: parsed.hostName,
            domain: domain,
            hostPublicKeyFingerprint: parsed.hostPublicKeyFingerprint,
            port: parsed.port,
            endpoint: endpoint
        )
    }
}

public enum NearbyMacEvent: Equatable, Sendable {
    case macs([DiscoveredLocalHost])
    case access(isAllowed: Bool)
}

public final class BonjourDiscoveryBrowser: @unchecked Sendable {
    private static let policyDenied: DNSServiceErrorType = -65570

    private let browser: NWBrowser
    private let queue: DispatchQueue

    public init(domain: String? = nil, queueLabel: String = "uk.co.comonad.vetro.bonjour") {
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: BonjourHostAdvertisement.serviceType,
            domain: domain
        )
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        browser = NWBrowser(for: descriptor, using: parameters)
        queue = DispatchQueue(label: queueLabel)
    }

    static func isAllowed(in state: NWBrowser.State) -> Bool? {
        switch state {
        case .ready: true
        case .waiting(.dns(policyDenied)), .failed(.dns(policyDenied)): false
        default: nil
        }
    }

    public func start(
        onAccess: (@Sendable (Bool) -> Void)? = nil,
        onUpdate: @escaping @Sendable ([DiscoveredLocalHost]) -> Void
    ) {
        browser.stateUpdateHandler = { state in
            if let isAllowed = Self.isAllowed(in: state) {
                onAccess?(isAllowed)
            }
        }
        browser.browseResultsChangedHandler = { results, _ in
            let hosts = results.compactMap { result -> DiscoveredLocalHost? in
                guard case let .bonjour(txtRecord) = result.metadata else {
                    return nil
                }
                return DiscoveredLocalHost.from(endpoint: result.endpoint, txtRecord: txtRecord)
            }
            onUpdate(hosts.sorted { $0.serviceName < $1.serviceName })
        }
        browser.start(queue: queue)
    }

    public func stop() {
        browser.cancel()
    }

    public static func events() -> AsyncStream<NearbyMacEvent> {
        AsyncStream { continuation in
            let browser = BonjourDiscoveryBrowser()
            continuation.onTermination = { _ in browser.stop() }
            browser.start(
                onAccess: { continuation.yield(.access(isAllowed: $0)) },
                onUpdate: { continuation.yield(.macs($0)) }
            )
        }
    }

    public static func updates() -> AsyncStream<[DiscoveredLocalHost]> {
        AsyncStream { continuation in
            let browser = BonjourDiscoveryBrowser()
            continuation.onTermination = { _ in browser.stop() }
            browser.start { continuation.yield($0) }
        }
    }
}
