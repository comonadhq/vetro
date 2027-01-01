import Foundation

enum SessionPage: CaseIterable, Equatable, Sendable {
    case workspace
    case arriving
    case held
    case macs
    case locked

    init(connection: ClientConnectionState, failover: FailoverStatus, isHeld: Bool, isLocked: Bool) {
        switch (connection, failover) {
        case (.connected, _): self = isHeld && !isLocked ? .arriving : .workspace
        case _ where isLocked: self = .locked
        case (_, .exhausted), (.failed, _), (.connecting, _), (.pairing, _): self = .macs
        case (.disconnected, _), (.reconnecting, _): self = isHeld ? .held : .macs
        }
    }
}

struct HeldWords: Equatable {
    let title: LocalizedStringResource
    let line: LocalizedStringResource
}

struct DroppedVisit: Equatable {
    let publicKeyHex: String
    let hasGamepad: Bool
}

struct HeldPlace: Equatable {
    static let patience = Duration.seconds(10)
    static let longestArrival = Duration.seconds(2)

    let macName: String
    let publicKeyHex: String
    let ways: [MacWay]
    var startedAt = ContinuousClock.now
    var frost: PrivacyFrost?

    func words(for status: FailoverStatus, isLong: Bool) -> HeldWords {
        switch status {
        case .waitingForNetwork, .reconnectingAfterHostUpdate:
            HeldWords(title: status.titleText, line: status.detailText)
        case .idle, .reconnecting, .exhausted:
            HeldWords(title: "Finding \(macName) again…", line: isLong ? FailoverStatus.stillLooking : waysLine)
        }
    }

    private var waysLine: LocalizedStringResource {
        guard !ways.isEmpty else {
            return FailoverStatus.stillLooking
        }
        let names = ways.map { String(localized: $0.name) }.formatted(.list(type: .and))
        return "Trying \(names)…"
    }
}

extension WorkspaceStore {
    var sessionPage: SessionPage {
        SessionPage(
            connection: connectionState,
            failover: failoverStatus,
            isHeld: heldPlace != nil && lastErrorMessage == nil,
            isLocked: faceIDLockController.shouldBlockVideoFrames
        )
    }

    func holdPlace(of mac: PairedHostRecord?, reconnects: Bool) {
        productivity.droppedVisit = mac.map {
            DroppedVisit(publicKeyHex: $0.publicKeyHex, hasGamepad: screenSetup.hasGamepad)
        }
        guard reconnects, let mac, !faceIDLockController.shouldBlockVideoFrames,
              heldPlace?.publicKeyHex != mac.publicKeyHex
        else {
            return
        }
        heldPlace = HeldPlace(
            macName: mac.hostName,
            publicKeyHex: mac.publicKeyHex,
            ways: waysToTry(mac),
            frost: faceIDLockController.sceneState == .background
                ? nil : privacyCoverCoordinator.frostOfTheScreen(cells: coverCells, picture: videoRenderer.displayLayer)
        )
    }

    func releasePlace() {
        guard heldPlace != nil else {
            return
        }
        heldPlace = nil
        refreshConnectionActivity()
    }

    func forgetHeldPicture() {
        heldPlace?.frost = nil
    }

    var returnsToAVisit: Bool {
        guard let visit = productivity.droppedVisit else {
            return false
        }
        return visit.publicKeyHex == failoverTargetHost?.publicKeyHex
    }

    func returnToDroppedVisit() -> Bool {
        let visit = productivity.droppedVisit
        productivity.droppedVisit = nil
        guard let visit, visit.publicKeyHex == activeConnectedHostPublicKeyHex else {
            return false
        }
        if visit.hasGamepad, isGamepadKnown {
            setGamepad(isOn: true)
        }
        return true
    }

    func settlePlace() {
        guard heldPlace != nil else {
            return
        }
        let session = activeSessionToken
        let longestArrival = firstScreen.longestArrival
        Task { [weak self] in
            let end = ContinuousClock.now + longestArrival
            while let self, activeSessionToken == session, waitsForTheFirstPicture, end > .now {
                try? await Task.sleep(for: .milliseconds(16))
            }
            if let self, activeSessionToken == session {
                releasePlace()
            }
        }
    }

    private var waitsForTheFirstPicture: Bool {
        connectionState.isConnected && videoRenderer.presentedSurfaceRevision == nil && sessionQuestion == nil
    }

    private func waysToTry(_ mac: PairedHostRecord) -> [MacWay] {
        let saved = Set(mac.parsedRoutes.map(MacWay.init))
        return MacWay.allCases.filter { way in
            switch way {
            case .wifi: saved.contains(way) || mac.discovered(in: discoveredHosts) != nil
            case .tailscale: saved.contains(way) && isRemoteAccessOn && tailnetSettings.hasStoredSignIn
            case .cloudflare: saved.contains(way)
            }
        }
    }
}
