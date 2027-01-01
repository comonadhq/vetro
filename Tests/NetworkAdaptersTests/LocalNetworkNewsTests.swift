import dnssd
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("News about the local network")
struct LocalNetworkNewsTests {
    private static let denied = NWError.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))

    @Test("Only the refusal of macOS is a refusal [control:local-network-news]")
    func onlyTheRefusalCounts() {
        let other = NWError.dns(DNSServiceErrorType(kDNSServiceErr_NameConflict))
        #expect(localNetworkNews(from: .waiting(Self.denied)) == .denied)
        #expect(localNetworkNews(from: .failed(Self.denied)) == .denied)
        for state in [NWListener.State.setup, .ready, .cancelled, .waiting(other), .failed(.posix(.EADDRINUSE))] {
            #expect(localNetworkNews(from: state) == nil, "\(state)")
        }
    }

    @Test("The listener tells the refusal and keeps the handler of its start [control:local-network-handler]")
    func handlerOfTheStartStays() {
        let seen = Mutex((states: 0, news: [LocalNetworkNews]()))
        let handler = listenerStateHandler(after: { _ in seen.withLock { $0.states += 1 } }, tell: { news in
            seen.withLock { $0.news.append(news) }
        })
        handler(.ready)
        handler(.waiting(Self.denied))
        handler(.cancelled)
        #expect(seen.withLock { $0.states } == 3)
        #expect(seen.withLock { $0.news } == [.denied])
    }
}
