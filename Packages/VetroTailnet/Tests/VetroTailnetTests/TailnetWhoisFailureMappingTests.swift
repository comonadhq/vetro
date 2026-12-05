import NetworkAdapters
import Testing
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
}
