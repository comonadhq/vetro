import Foundation
import NetworkAdapters

typealias NearbyMacEvents = @Sendable () -> AsyncStream<NearbyMacEvent>

enum LocalNetworkAccess: Equatable, Sendable {
    case unknown
    case asking
    case allowed
    case refused
}

enum FirstMacPreference {
    static let answeredKey = "uk.co.comonad.vetro.client.localNetworkAnswered"
    static let sentKey = "uk.co.comonad.vetro.client.macAddressSent"
}

struct NearbySearch {
    fileprivate enum Question {
        case ahead
        case onScreen
        case answered
    }

    fileprivate(set) var access = LocalNetworkAccess.unknown
    fileprivate(set) var hasSentAddress = false
    var events: NearbyMacEvents?
    var beat = Duration.milliseconds(400)
    fileprivate var question = Question.answered
    fileprivate var search: Task<Void, Never>?
    fileprivate var settling: Task<Void, Never>?

    var isSearching: Bool {
        search != nil
    }

    var isQuestionOpen: Bool {
        access == .asking && question != .answered
    }

    mutating func sceneChanged(isActive: Bool) {
        switch (question, isActive) {
        case (.ahead, false): question = .onScreen
        case (.onScreen, true): question = .answered
        case (.ahead, true), (.onScreen, false), (.answered, _): break
        }
    }
}

extension WorkspaceStore {
    private var firstMacDefaults: UserDefaults? {
        productivityConfig.toolbarDefaults
    }

    var newNearbyMacs: [DiscoveredLocalHost] {
        let paired = Set(pairedHosts.map { String($0.publicKeyHex.prefix(16)) })
        return discoveredHosts.filter { !paired.contains($0.hostPublicKeyFingerprint) }
    }

    var missesLocalNetwork: Bool {
        guard nearby.access == .refused else {
            return false
        }
        guard !pairedHosts.isEmpty else {
            return true
        }
        return lastNetworkPathSnapshot?.kind != .cellular && pairedHosts.contains { macState(of: $0).isOutOfTouch }
    }

    func startNearbySearchIfAnswered() {
        if let firstMacDefaults {
            nearby.hasSentAddress = firstMacDefaults.bool(forKey: FirstMacPreference.sentKey)
        }
        if !pairedHosts.isEmpty || firstMacDefaults?.bool(forKey: FirstMacPreference.answeredKey) == true {
            startNearbySearch()
        }
    }

    func askForLocalNetwork() {
        guard nearby.events != nil, !nearby.isSearching else {
            return
        }
        nearby.access = .asking
        nearby.question = .ahead
        startNearbySearch()
        settleLocalNetwork(as: .unknown)
    }

    func searchAgainAfterRefusal() {
        guard nearby.access == .refused else {
            return
        }
        stopNearbySearch()
        startNearbySearch()
    }

    func stopNearbySearch() {
        nearby.search?.cancel()
        nearby.search = nil
        nearby.settling?.cancel()
        nearby.settling = nil
    }

    func waitForLocalNetworkAnswer() async {
        while nearby.access == .asking, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func noteAddressSent(_ isSent: Bool) {
        guard nearby.hasSentAddress != isSent else {
            return
        }
        nearby.hasSentAddress = isSent
        firstMacDefaults?.set(isSent, forKey: FirstMacPreference.sentKey)
    }

    private func startNearbySearch() {
        guard let events = nearby.events, !nearby.isSearching else {
            return
        }
        nearby.search = Task { [weak self] in
            for await event in events() {
                self?.note(event)
            }
        }
    }

    private func note(_ event: NearbyMacEvent) {
        switch event {
        case let .macs(macs):
            discoveredHosts = macs
            if !macs.isEmpty {
                setLocalNetwork(.allowed)
            }
        case .access(isAllowed: true):
            setLocalNetwork(.allowed)
        case .access(isAllowed: false):
            settleLocalNetwork(as: .refused)
        }
    }

    private func settleLocalNetwork(as answer: LocalNetworkAccess) {
        nearby.settling?.cancel()
        nearby.settling = Task { [weak self, beat = nearby.beat] in
            var quietBeats = 0
            while quietBeats < 3 {
                guard await (try? Task.sleep(for: beat)) != nil, let store = self else {
                    return
                }
                quietBeats = store.isSceneActive ? quietBeats + 1 : 0
            }
            self?.setLocalNetwork(answer)
        }
    }

    private func setLocalNetwork(_ answer: LocalNetworkAccess) {
        nearby.settling?.cancel()
        nearby.settling = nil
        guard nearby.access != answer else {
            return
        }
        nearby.access = answer
        if answer != .unknown {
            firstMacDefaults?.set(true, forKey: FirstMacPreference.answeredKey)
        }
    }
}
