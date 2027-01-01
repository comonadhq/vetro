import Foundation

enum FirstScreenNotice: CaseIterable, Sendable {
    case waking
    case connecting
    case reconnection
    case ended
    case planWait
    case localNetworkOff
    case problem
    case unfinishedFile
    case returnToMac

    var isOfOneMac: Bool {
        switch self {
        case .waking, .connecting, .ended: true
        case .reconnection, .planWait, .localNetworkOff, .problem, .unfinishedFile, .returnToMac: false
        }
    }
}

enum FirstScreenNoticePlace: Equatable, Sendable {
    case nowhere
    case anyPage
    case page(publicKeyHex: String)
}

extension WorkspaceStore {
    func notices(onPageOf mac: PairedHostRecord?) -> [FirstScreenNotice] {
        FirstScreenNotice.allCases.filter { notice in
            switch place(of: notice) {
            case .nowhere: false
            case .anyPage: true
            case let .page(publicKeyHex): mac == nil || mac?.publicKeyHex == publicKeyHex
            }
        }
    }

    func noticesAboveTheList(of macs: [PairedHostRecord]) -> [FirstScreenNotice] {
        FirstScreenNotice.allCases.filter { notice in
            switch place(of: notice) {
            case .nowhere: false
            case .anyPage: true
            case let .page(key): !notice.isOfOneMac || !macs.contains { $0.publicKeyHex == key }
            }
        }
    }

    func noticesInCard(of mac: PairedHostRecord) -> [FirstScreenNotice] {
        FirstScreenNotice.allCases.filter { notice in
            notice.isOfOneMac && place(of: notice) == .page(publicKeyHex: mac.publicKeyHex)
        }
    }

    func hasNoticeOnAnotherPage(_ mac: PairedHostRecord) -> Bool {
        hasNotice(mac) && activity(of: mac) == nil && mac.publicKeyHex != shownMac?.publicKeyHex
    }

    var macsInTheSidebar: [PairedHostRecord] {
        let group = Set(hosts(inGroupID: selectedGroupID).map(\.publicKeyHex))
        return orderedMacs(inGroupID: nil).filter { group.contains($0.publicKeyHex) || hasNotice($0) }
    }

    func isWaitingForNetwork(of mac: PairedHostRecord) -> Bool {
        failoverStatus.isWaitingForNetwork && failoverTargetHost?.publicKeyHex == mac.publicKeyHex
    }

    func canConnect(to mac: PairedHostRecord) -> Bool {
        !isWaitingForNetwork(of: mac) && pendingConnectAttempt?.hostPublicKeyHex != mac.publicKeyHex
    }

    func isReconnecting(to mac: PairedHostRecord) -> Bool {
        failoverStatus.isReconnecting && failoverTargetHost?.publicKeyHex == mac.publicKeyHex
    }

    func activity(of mac: PairedHostRecord) -> LocalizedStringResource? {
        if pendingWakeAttempt?.hostPublicKeyHex == mac.publicKeyHex {
            return "Waking"
        }
        if isReconnecting(to: mac) { return "Reconnecting…" }
        return pendingConnectAttempt?.hostPublicKeyHex == mac.publicKeyHex ? "Connecting" : nil
    }

    func line(of mac: PairedHostRecord) -> LocalizedStringResource {
        activity(of: mac) ?? macState(of: mac).shortLine(isNetworkCardShown: failoverStatus.isWaitingForNetwork)
    }

    var endOnAnotherPage: EndedSession? {
        notices(onPageOf: shownMac).contains(.ended) ? nil : endedSession
    }

    private func hasNotice(_ mac: PairedHostRecord) -> Bool {
        FirstScreenNotice.allCases.contains { place(of: $0) == .page(publicKeyHex: mac.publicKeyHex) }
    }

    private func place(of notice: FirstScreenNotice) -> FirstScreenNoticePlace {
        switch notice {
        case .waking:
            pendingWakeAttempt.map { page(of: $0.hostPublicKeyHex) } ?? .nowhere
        case .connecting:
            pendingConnectAttempt.map { page(of: $0.hostPublicKeyHex) } ?? .nowhere
        case .reconnection:
            failoverStatus.isVisible ? page(of: failoverTargetHost?.publicKeyHex) : .nowhere
        case .ended:
            endedSession.map { isToldByAwayCard($0) ? .nowhere : page(of: $0.hostPublicKeyHex) } ?? .nowhere
        case .planWait:
            isWaitingForPlan ? .anyPage : .nowhere
        case .localNetworkOff:
            missesLocalNetwork ? .anyPage : .nowhere
        case .problem:
            lastErrorMessage == nil ? .nowhere : .anyPage
        case .unfinishedFile:
            unfinishedFileText == nil ? .nowhere : .anyPage
        case .returnToMac:
            returnMac == nil ? .nowhere : .anyPage
        }
    }

    func isToldByAwayCard(_ ended: EndedSession) -> Bool {
        guard case .notConnected = ended.end,
              let mac = pairedHosts.first(where: { $0.publicKeyHex == ended.hostPublicKeyHex })
        else {
            return false
        }
        return awayCard(of: mac) == .away
    }

    private func page(of publicKeyHex: String?) -> FirstScreenNoticePlace {
        guard let publicKeyHex, pairedHosts.contains(where: { $0.publicKeyHex == publicKeyHex }) else {
            return .anyPage
        }
        return .page(publicKeyHex: publicKeyHex)
    }
}
