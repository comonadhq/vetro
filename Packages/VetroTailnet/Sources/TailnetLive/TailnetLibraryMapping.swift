import Foundation
import NetworkAdapters
import TransportCore
import VetroTailnet

extension TailnetDriverError {
    init(_ failure: TailnetLibraryError, peer: TailnetStableNodeID? = nil) {
        switch failure.code {
        case .unknownHandle, .notStarted:
            self = .notStarted
        case .peerNotFound:
            self = peer.map(TailnetDriverError.peerNotFound)
                ?? .library(code: failure.code.number, message: failure.message)
        case .stateUnreadable:
            self = .stateUnreadable
        case .relayFailed:
            self = .relayFailed(failure.message)
        case .invalidConfig, .failed:
            self = .library(code: failure.code.number, message: failure.message)
        }
    }

    init(invalidReply detail: String) {
        self.init(TailnetLibraryError(code: .failed, message: "the library reply holds \(detail)"))
    }
}

private extension TailnetLibraryError.Code {
    var number: Int32 {
        switch self {
        case .unknownHandle: 1
        case .invalidConfig: 2
        case .notStarted: 3
        case .peerNotFound: 4
        case .stateUnreadable: 5
        case .relayFailed: 6
        case .failed: 7
        }
    }
}

extension NetworkAdapterError {
    init(whoisFailure failure: TailnetLibraryError) {
        switch failure.code {
        case .unknownHandle, .notStarted, .invalidConfig, .stateUnreadable, .relayFailed, .failed:
            self = .tailscaleLocalAPIUnavailable(failure.message)
        case .peerNotFound:
            self = .tailscalePeerDenied(failure.message)
        }
    }
}

extension TailnetNodeStatus {
    init(_ status: TailnetLibraryStatus) throws(TailnetDriverError) {
        var peers: [TailnetPeerStatus] = []
        for peer in status.peers {
            try peers.append(TailnetPeerStatus(peer))
        }
        try self.init(
            backendState: TailnetBackendState(libraryName: status.backendState),
            signInURL: status.signInURL.map { url throws(TailnetDriverError) in
                switch checkSignInApprovalURL(url.absoluteString) {
                case let .success(approved):
                    approved.url
                case let .failure(reason):
                    throw TailnetDriverError(invalidReply: "an invalid sign-in URL (\(reason))")
                }
            },
            selfNode: status.selfNode.map { node throws(TailnetDriverError) in try TailnetSelf(node) },
            homeRelayRegion: status.homeRelayRegion,
            peers: peers
        )
    }
}

private extension TailnetBackendState {
    init(libraryName name: String) throws(TailnetDriverError) {
        switch name {
        case "NoState": self = .noState
        case "NeedsLogin": self = .needsLogin
        case "NeedsMachineAuth": self = .needsMachineAuth
        case "Stopped": self = .stopped
        case "Starting": self = .starting
        case "Running": self = .running
        default: throw TailnetDriverError(invalidReply: "the unknown backend state \(name)")
        }
    }
}

private extension TailnetSelf {
    init(_ node: TailnetLibrarySelf) throws(TailnetDriverError) {
        do throws(TailnetParseError) {
            try self.init(
                stableNodeID: TailnetStableNodeID(validating: node.stableNodeID),
                nodeName: TailnetNodeName(validating: node.nodeName),
                account: TailnetAccount(
                    loginName: node.loginName,
                    tailnetName: node.tailnetName,
                    magicDNSSuffix: node.magicDNSSuffix
                ),
                addresses: node.addresses,
                keyExpiry: node.keyExpiry
            )
        } catch {
            throw TailnetDriverError(invalidReply: "\(error)")
        }
    }
}

private extension TailnetPeerStatus {
    init(_ peer: TailnetLibraryPeer) throws(TailnetDriverError) {
        do throws(TailnetParseError) {
            try self.init(
                stableNodeID: TailnetStableNodeID(validating: peer.stableNodeID),
                hostName: peer.hostName,
                dnsName: peer.dnsName,
                pathInput: TailnetPeerPathInput(
                    isOnline: peer.isOnline,
                    currentAddress: peer.currentAddress,
                    peerRelayAddress: peer.peerRelayAddress,
                    isActive: peer.isActive
                ),
                lastPing: peer.lastPing.map(TailnetPingResult.init)
            )
        } catch {
            throw TailnetDriverError(invalidReply: "\(error)")
        }
    }
}

extension TailnetPingResult {
    init(_ ping: TailnetLibraryPing) {
        switch ping {
        case let .reply(latencySeconds):
            self = .reply(latency: .seconds(latencySeconds))
        case .timedOut:
            self = .timedOut
        }
    }
}

extension TailscalePeerIdentity {
    init(_ whois: TailnetLibraryWhois) throws(NetworkAdapterError) {
        guard !whois.isExpired else {
            throw .tailscalePeerDenied("the key of the peer is expired")
        }
        do throws(TailnetParseError) {
            try self.init(
                nodeID: TailnetStableNodeID(validating: whois.stableNodeID).rawValue,
                loginName: whois.loginName,
                tags: Set(whois.tags),
                isOnline: whois.isOnline ?? true
            )
        } catch {
            throw .tailscalePeerDenied("the whois reply holds \(error)")
        }
    }
}

extension TailnetEndpoint {
    init?(relaySource: String) {
        guard let colon = relaySource.lastIndex(of: ":"),
              let port = UInt16(relaySource[relaySource.index(after: colon)...])
        else {
            return nil
        }
        let host = relaySource[..<colon]
        let address = host.hasPrefix("[") && host.hasSuffix("]") ? host.dropFirst().dropLast() : host
        self.init(address: String(address), port: port)
    }
}
