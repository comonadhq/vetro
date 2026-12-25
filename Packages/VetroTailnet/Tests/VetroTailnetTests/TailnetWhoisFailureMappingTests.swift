import Foundation
import NetworkAdapters
import Testing
import TransportCore
import VetroTailnet
@testable import TailnetLive

@Suite("A whois failure counts as a peer denial only when the library knows no such peer")
struct TailnetWhoisFailureMappingTests {
    @Test("Only peerNotFound denies the peer, and each other failure is an unavailable lookup", arguments: [
        (TailnetLibraryError.Code.peerNotFound, true),
        (.failed, false),
        (.relayFailed, false),
        (.notStarted, false)
    ])
    func whoisFailureMapsToADenialOnlyForAnUnknownPeer(code: TailnetLibraryError.Code, isDenial: Bool) {
        let failure = TailnetLibraryError(code: code, message: "whois")
        let mapped = NetworkAdapterError(whoisFailure: failure)
        #expect(mapped == (isDenial ? .tailscalePeerDenied("whois") : .tailscaleLocalAPIUnavailable("whois")))
    }

    @Test("A peer with an expired key is a denial, not an offline peer [control:whois-expired-key-denied]")
    func expiredPeerKeyIsADenial() throws {
        let expired = try whois(online: "true", expired: true)
        let offline = try whois(online: "false", expired: false)
        let unknown = try whois(online: "null", expired: false)

        #expect(throws: NetworkAdapterError.tailscalePeerDenied("the key of the peer is expired")) {
            try TailscalePeerIdentity(expired)
        }
        #expect(try TailscalePeerIdentity(offline).isOnline == false)
        #expect(try TailscalePeerIdentity(unknown).isOnline == true)
    }

    private func whois(online: String, expired: Bool) throws -> TailnetLibraryWhois {
        try JSONDecoder().decode(TailnetLibraryWhois.self, from: Data("""
        {"Node": {"StableID": "nPhone2", "Online": \(online), "Expired": \(expired)},
         "UserProfile": {"LoginName": "owner@example.com"}}
        """.utf8))
    }
}
