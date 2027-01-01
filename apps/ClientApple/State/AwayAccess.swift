import Foundation
import NetworkAdapters
import TransportCore

enum AwayStep: Equatable, Sendable {
    case setUpMac
    case connectDevice(TailnetReach)
    case ready

    init(reach: TailnetReach, hasCloudflare: Bool) {
        self = switch reach {
        case .lanOnly: hasCloudflare ? .ready : .setUpMac
        case .ready, .connected: .ready
        case .turnOn, .signIn, .renew, .finishSignIn, .awaitingApproval, .contactingTailscale, .wrongAccount,
             .findingRoute, .offline, .failed:
            .connectDevice(reach)
        }
    }

    var isOffered: Bool {
        self == .setUpMac || self == .connectDevice(.signIn)
    }
}

enum HomeWay: Equatable, Sendable {
    case works
    case silent(MacState)
    case unseen

    var state: WayState {
        switch self {
        case .works: .works
        case .silent: .broken
        case .unseen: .notSetUp
        }
    }

    var line: LocalizedStringResource {
        switch self {
        case .works: "Same network. This works now."
        case let .silent(state): state.line
        case .unseen: "Same network. Nothing to set up."
        }
    }
}

enum AwayWish: String, Sendable {
    case none
    case remind
    case closed
}

struct AwayFacts: Equatable, Sendable {
    let step: AwayStep
    let state: MacState
    var wish = AwayWish.none
    var isHere = false
    var isAskedNow = false
}

enum AwayCard: Equatable, Sendable {
    case away
    case back
    case help(TailnetReach)

    static func of(_ facts: AwayFacts) -> Self? {
        switch facts.step {
        case .setUpMac:
            if facts.state == .missed(.awayFromItsWiFi) {
                return facts.wish == .none || facts.isAskedNow ? .away : nil
            }
            return facts.isHere && facts.wish == .remind ? .back : nil
        case let .connectDevice(reach):
            return reach.needsHelp(in: facts.state) ? .help(reach) : nil
        case .ready:
            return nil
        }
    }
}

extension TailnetReach {
    var isOfTheDevice: Bool {
        switch self {
        case .renew, .awaitingApproval, .finishSignIn: true
        case .lanOnly, .turnOn, .signIn, .contactingTailscale, .wrongAccount, .findingRoute, .offline, .ready,
             .connected, .failed:
            false
        }
    }

    fileprivate func needsHelp(in state: MacState) -> Bool {
        switch self {
        case .wrongAccount: true
        case .contactingTailscale, .findingRoute: state == .checking || state.isOutOfTouch
        case .turnOn, .signIn, .offline, .failed: state.isOutOfTouch
        case .renew, .awaitingApproval, .finishSignIn, .lanOnly, .ready, .connected: false
        }
    }
}

struct AwayRuntime {
    var wishes: [String: AwayWish] = [:]
    var askedNow: Set<String> = []
    var hadLocalSession = false
    var isOfferClosed = false
    var newInSession: String?
    var couldOnlyWatch = false
}

enum AwayPreference {
    static let wishKey = "uk.co.comonad.vetro.client.awayWish."
    static let localSessionKey = "uk.co.comonad.vetro.client.awayHadLocalSession"
    static let offerClosedKey = "uk.co.comonad.vetro.client.awayOfferClosed"

    static func load(macs: [String], from defaults: UserDefaults) -> AwayRuntime {
        var runtime = AwayRuntime()
        for mac in macs {
            runtime.wishes[mac] = defaults.string(forKey: wishKey + mac).flatMap(AwayWish.init)
        }
        runtime.hadLocalSession = defaults.bool(forKey: localSessionKey)
        runtime.isOfferClosed = defaults.bool(forKey: offerClosedKey)
        return runtime
    }
}

extension WorkspaceStore {
    private var awayDefaults: UserDefaults? {
        productivityConfig.toolbarDefaults
    }

    func restoreAwayWishes() {
        if let awayDefaults {
            away = AwayPreference.load(macs: pairedHosts.map(\.publicKeyHex), from: awayDefaults)
        }
    }

    func awayStep(of mac: PairedHostRecord) -> AwayStep {
        AwayStep(reach: tailnetReach(for: mac), hasCloudflare: mac.cloudflareNamedRoute != nil)
    }

    func awayCard(of mac: PairedHostRecord) -> AwayCard? {
        AwayCard.of(AwayFacts(
            step: awayStep(of: mac),
            state: macState(of: mac),
            wish: away.wishes[mac.publicKeyHex] ?? .none,
            isHere: isAtTheMac(mac),
            isAskedNow: away.askedNow.contains(mac.publicKeyHex)
        ))
    }

    func isHere(_ mac: PairedHostRecord) -> Bool {
        firstScreen.localAnswers[mac.publicKeyHex] != nil || mac.discovered(in: discoveredHosts) != nil
    }

    func isAtTheMac(_ mac: PairedHostRecord) -> Bool {
        let hasLocalNetwork = lastNetworkPathSnapshot?.hasLocalNetworkInterface ?? true
        return mac.discovered(in: discoveredHosts) != nil
            || hasLocalNetwork && firstScreen.localAnswers[mac.publicKeyHex] != nil
    }

    func homeWay(of mac: PairedHostRecord) -> HomeWay {
        let isOpenHere = isInSession(with: mac) && activeTransportRoute?.isLocalNetwork == true
        guard !isOpenHere, !answeredHere(mac) else {
            return .works
        }
        let state = macState(of: mac)
        return isHere(mac) && state.isOutOfTouch ? .silent(state) : .unseen
    }

    func offersAway(_ mac: PairedHostRecord) -> Bool {
        awayStep(of: mac).isOffered && mac.cloudflareNamedRoute == nil
    }

    func isInSession(with mac: PairedHostRecord) -> Bool {
        connectionState.isConnected && activeConnectedHostPublicKeyHex == mac.publicKeyHex
    }

    var macToOfferAway: PairedHostRecord? {
        guard away.hadLocalSession, !away.isOfferClosed,
              touchAndToolbar.hasEndedPractice || away.couldOnlyWatch,
              !pairedHosts.contains(where: { awayCard(of: $0) != nil })
        else {
            return nil
        }
        return orderedMacs(inGroupID: nil).first { mac in
            isAtTheMac(mac) && offersAway(mac) && away.wishes[mac.publicKeyHex] != .closed
        }
    }

    func macOfDeviceReach(onPageOf mac: PairedHostRecord? = nil) -> PairedHostRecord? {
        (mac.map { [$0] } ?? pairedHosts).first { tailnetReach(for: $0).isOfTheDevice }
    }

    func setAwayWish(_ wish: AwayWish, for mac: PairedHostRecord) {
        if let endedSession, endedSession.hostPublicKeyHex == mac.publicKeyHex, isToldByAwayCard(endedSession) {
            dismissCard()
        }
        away.wishes[mac.publicKeyHex] = wish
        away.askedNow.remove(mac.publicKeyHex)
        awayDefaults?.set(wish.rawValue, forKey: AwayPreference.wishKey + mac.publicKeyHex)
    }

    func closeAwayOffer() {
        away.isOfferClosed = true
        awayDefaults?.set(true, forKey: AwayPreference.offerClosedKey)
    }

    func noteLocalSessionEnd() {
        guard !away.hadLocalSession else {
            return
        }
        away.hadLocalSession = true
        awayDefaults?.set(true, forKey: AwayPreference.localSessionKey)
    }

    func forgetAwayWish(ofMac publicKeyHex: String) {
        away.wishes[publicKeyHex] = nil
        away.askedNow.remove(publicKeyHex)
        if away.newInSession == publicKeyHex {
            away.newInSession = nil
        }
        awayDefaults?.removeObject(forKey: AwayPreference.wishKey + publicKeyHex)
    }

    func openAwayPage(of mac: PairedHostRecord) {
        closeAwayOffer()
        openPage = .macDetailsPage(mac, .awayAccess)
    }

    var macOfTailnetSignIn: PairedHostRecord? {
        guard case let .signIn(mac: key?) = tailnetSignInSheet else {
            return nil
        }
        return pairedHosts.first { $0.publicKeyHex == key }
    }

    func needsSessionForSignIn(to mac: PairedHostRecord) -> Bool {
        isHere(mac) && !macState(of: mac).isOutOfTouch && planAccess == .open && !connectionState.isConnected
    }

    func connectThisDevice(to mac: PairedHostRecord) {
        away.newInSession = nil
        if needsSessionForSignIn(to: mac) {
            openMac(mac, at: .thisDeviceSignIn)
        } else {
            tailnetSignInSheet = .signIn(mac: mac.publicKeyHex)
        }
    }

    func openTailnetSignIn(_ sheet: TailnetSignInSheet) {
        if case let .signIn(mac: key?) = sheet, let mac = pairedHosts.first(where: { $0.publicKeyHex == key }) {
            connectThisDevice(to: mac)
        } else {
            tailnetSignInSheet = sheet
        }
    }

    func openSignInOfThisDevice() {
        if let key = activeConnectedHostPublicKeyHex, tailnetSignInSheet == nil {
            tailnetSignInSheet = .signIn(mac: key)
        }
    }

    var macToFinishInSession: PairedHostRecord? {
        guard let key = away.newInSession, key == activeConnectedHostPublicKeyHex,
              activeTransportRoute?.isLocalNetwork == true,
              touchAndToolbar.practice == nil || !connectionState.isHostInputEnabled,
              let mac = pairedHosts.first(where: { $0.publicKeyHex == key }),
              offersAway(mac), awayStep(of: mac) == .connectDevice(.signIn)
        else {
            return nil
        }
        return mac
    }
}

extension PairedHostRecord {
    var isOnlyLocal: Bool {
        !parsedRoutes.isEmpty && parsedRoutes.allSatisfy(\.isLocalNetwork)
    }
}
