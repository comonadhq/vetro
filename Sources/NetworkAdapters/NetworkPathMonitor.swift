import Foundation
import Network
import Synchronization

public enum NetworkPathKind: Equatable, Sendable {
    case wifi
    case wiredEthernet
    case cellular
    case other
    case unsatisfied
}

public struct NetworkPathSnapshot: Equatable, Sendable {
    public let isSatisfied: Bool
    public let kind: NetworkPathKind
    public let interfaceIdentifiers: Set<String>
    public let gatewayIdentifiers: Set<String>

    public var hasLocalNetworkInterface: Bool {
        isSatisfied && (kind == .wifi || kind == .wiredEthernet)
    }

    public init(
        isSatisfied: Bool,
        kind: NetworkPathKind,
        interfaceIdentifiers: Set<String> = [],
        gatewayIdentifiers: Set<String> = []
    ) {
        self.isSatisfied = isSatisfied
        self.kind = kind
        self.interfaceIdentifiers = interfaceIdentifiers
        self.gatewayIdentifiers = gatewayIdentifiers
    }

    public static func from(_ path: NWPath) -> Self {
        let isSatisfied = path.status == .satisfied
        let kind: NetworkPathKind = if !isSatisfied {
            .unsatisfied
        } else if path.usesInterfaceType(.wiredEthernet) {
            .wiredEthernet
        } else if path.usesInterfaceType(.wifi) {
            .wifi
        } else if path.usesInterfaceType(.cellular) {
            .cellular
        } else {
            .other
        }
        let interfaces = Set(path.availableInterfaces.map { "\($0.name):\($0.index)" })
        let gateways = Set(path.gateways.map { "\($0)" })
        return Self(
            isSatisfied: isSatisfied,
            kind: kind,
            interfaceIdentifiers: interfaces,
            gatewayIdentifiers: gateways
        )
    }
}

public protocol NetworkPathMonitoring: Sendable {
    func updates() -> AsyncStream<NetworkPathSnapshot>
}

public final class SystemNetworkPathMonitor: NetworkPathMonitoring, Sendable {
    private let queueLabel: String

    public init(queueLabel: String = "uk.co.comonad.vetro.network.path-monitor") {
        self.queueLabel = queueLabel
    }

    public func updates() -> AsyncStream<NetworkPathSnapshot> {
        let (stream, continuation) = AsyncStream<NetworkPathSnapshot>.makeStream(
            bufferingPolicy: .bufferingNewest(16)
        )
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: queueLabel)
        let lastEmitted = Mutex<NetworkPathSnapshot?>(nil)

        monitor.pathUpdateHandler = { path in
            let snapshot = NetworkPathSnapshot.from(path)
            let shouldYield = lastEmitted.withLock { previous -> Bool in
                if previous == snapshot {
                    return false
                }
                previous = snapshot
                return true
            }
            if shouldYield {
                continuation.yield(snapshot)
            }
        }
        continuation.onTermination = { _ in
            monitor.cancel()
        }
        monitor.start(queue: queue)
        return stream
    }
}
