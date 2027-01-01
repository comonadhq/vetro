import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI

enum AlertAction: Equatable, Sendable {
    case open
    case allow
    case deny
}

enum PendingAlertSource: Equatable, Sendable {
    case remoteAlert(UUID)
    case localNotice(UUID)

    var correlationID: UUID {
        switch self {
        case let .remoteAlert(id), let .localNotice(id): id
        }
    }
}

struct PendingAlertAction: Equatable, Sendable {
    let macKeyHex: String
    let source: PendingAlertSource
    let action: AlertAction
    let expiresAt: ContinuousClock.Instant
}

struct PendingAlertTap: Equatable, Sendable {
    let sealed: Data
    let date: Date
    let action: AlertAction
}

@MainActor
struct ClientAlerts {
    private static let key = "uk.co.comonad.vetro.client.approvalAlerts"
    private static let offerKey = "uk.co.comonad.vetro.client.alertOfferClosed"
    private static let arrivalKey = "uk.co.comonad.vetro.client.alertArrived"
    static let pendingActionTTL = Duration.seconds(15)

    private let preferences: any ClientPreferenceBackend
    var receiver: any ApprovalAlertReceiving
    var isDenied = false
    var isUnavailable = false
    var isAsking = false
    var timeToArrive = Duration.seconds(3)
    var awaited: (mac: PairedHostRecord, alert: ApprovalAlert)?
    var pendingAlertAction: PendingAlertAction?
    var pendingTap: PendingAlertTap?
    var tapID = UUID()
    var addresses: [Data] = []
    var hasLoadedPairings = false
    var generation = 0
    var isWanted = false
    private(set) var isOn: Bool
    private(set) var isOfferClosed: Bool
    private(set) var hasArrived: Bool

    init(
        receiver: any ApprovalAlertReceiving = NoAlertReceiver(),
        preferences: any ClientPreferenceBackend = UserDefaultsClientPreferenceBackend()
    ) {
        self.receiver = receiver
        self.preferences = preferences
        isOn = preferences.bool(forKey: Self.key)
        isOfferClosed = preferences.bool(forKey: Self.offerKey)
        hasArrived = preferences.bool(forKey: Self.arrivalKey)
    }

    mutating func noteArrival() {
        hasArrived = true
        preferences.set(true, forKey: Self.arrivalKey)
    }

    mutating func closeOffer() {
        isOfferClosed = true
        preferences.set(true, forKey: Self.offerKey)
    }

    mutating func turn(_ isOn: Bool) {
        self.isOn = isOn
        if !isOn {
            isWanted = false
            forgetTap()
        }
        preferences.set(isOn, forKey: Self.key)
    }

    mutating func forgetTap() {
        tapID = UUID()
        pendingTap = nil
        awaited = nil
        pendingAlertAction = nil
    }

    var isInThisBuild: Bool {
        receiver.route != .notInThisBuild
    }

    var block: FunctionBlock? {
        receiver.route == .noAccount ? .noCloudAccount : nil
    }
}

extension WorkspaceStore {
    func setAlerts(_ isOn: Bool) async {
        alerts.generation += 1
        alerts.isWanted = isOn
        alerts.isUnavailable = false
        let generation = alerts.generation
        guard isOn else {
            alerts.turn(false)
            surfaceLaunchCoordinator.cancelPendingAlert()
            sessionNotice?.show(nil)
            alerts.isDenied = false
            alerts.addresses = []
            await alerts.receiver.turnOff()
            return
        }
        if !alerts.hasLoadedPairings, pairedHosts.isEmpty { await loadPairedHosts() }
        guard alerts.hasLoadedPairings || !pairedHosts.isEmpty else {
            if alerts.generation == generation { alerts.isUnavailable = true }
            return
        }
        while generation == alerts.generation {
            let hosts = pairedHosts.map(\.publicKeyHex)
            let addresses = alertSeals.map(\.seal.address)
            guard addresses.count == hosts.count else {
                alerts.isUnavailable = true
                return
            }
            alerts.addresses = addresses
            let permission = await alerts.receiver.turnOn(addresses: addresses)
            guard generation == alerts.generation else {
                if !alerts.isWanted { await alerts.receiver.turnOff() }
                return
            }
            guard permission != .unavailable else {
                alerts.isUnavailable = true
                alerts.addresses = []
                return
            }
            if permission == .allowed, hosts != pairedHosts.map(\.publicKeyHex) { continue }
            alerts.turn(permission == .allowed)
            alerts.addresses = permission == .allowed ? addresses : []
            alerts.isDenied = permission == .denied
            if alerts.isDenied {
                surfaceLaunchCoordinator.cancelPendingAlert()
                sessionNotice?.show(nil)
            }
            return
        }
    }

    func refreshAlerts() {
        guard alerts.isOn, alerts.receiver.route == .ready,
              alerts.isUnavailable || alertSeals.map(\.seal.address) != alerts.addresses
        else {
            return
        }
        let generation = alerts.generation
        Task {
            guard alerts.isOn, generation == alerts.generation else { return }
            await setAlerts(true)
        }
    }

    func receiveAlert(_ sealed: Data, date: Date, tapped: Bool, action: AlertAction = .open) async -> Bool {
        guard alerts.isOn, sealed.count == CloudAlert.sealedByteCount else { return false }
        if tapped { alerts.forgetTap() }
        let tapID = alerts.tapID
        if pairedHosts.isEmpty, !alerts.hasLoadedPairings { await loadPairedHosts() }
        guard alerts.isOn, !tapped || alerts.tapID == tapID else { return false }
        let seals = alertSeals
        guard alerts.hasLoadedPairings || !pairedHosts.isEmpty, seals.count == pairedHosts.count else {
            if tapped { alerts.pendingTap = PendingAlertTap(sealed: sealed, date: date, action: action) }
            return false
        }
        guard let (mac, alert) = seals.lazy.compactMap({ mac, seal in
            seal.open(sealed).map { (mac, $0) }
        }).first else {
            return false
        }
        alerts.noteArrival()
        let inserted = history.record(
            .alert,
            of: mac.publicKeyHex,
            reference: alert.id,
            at: date,
            until: Date(timeIntervalSince1970: TimeInterval(alert.endsAtUnixSeconds))
        )
        let now = UInt64(Date.now.timeIntervalSince1970)
        if tapped { await openAlert(alert, mac: mac, atUnixSeconds: now, action: action) }
        return inserted && !alert.isLongOver(atUnixSeconds: now)
    }

    func retryAlertTap() async {
        guard let tap = alerts.pendingTap, alerts.isOn else { return }
        _ = await receiveAlert(tap.sealed, date: tap.date, tapped: true, action: tap.action)
    }

    func openAlert(
        _ sealed: Data,
        atUnixSeconds now: UInt64 = UInt64(Date().timeIntervalSince1970),
        action: AlertAction = .open
    ) async {
        if pairedHosts.isEmpty {
            await loadPairedHosts()
        }
        guard let (mac, alert) = alertSeals.lazy.compactMap({ mac, seal in
            seal.open(sealed).map { (mac, $0) }
        }).first else {
            return
        }
        await openAlert(alert, mac: mac, atUnixSeconds: now, action: action)
    }

    func openAlert(
        _ alert: ApprovalAlert,
        mac: PairedHostRecord,
        atUnixSeconds now: UInt64,
        action: AlertAction
    ) async {
        alerts.forgetTap()
        guard !alert.isLongOver(atUnixSeconds: now) else {
            sayThatRequestIsOver(of: mac)
            return
        }
        alerts.awaited = (mac, alert)
        if action != .open {
            alerts.pendingAlertAction = PendingAlertAction(
                macKeyHex: mac.publicKeyHex,
                source: .remoteAlert(alert.id),
                action: action,
                expiresAt: .now + ClientAlerts.pendingActionTTL
            )
        }
        guard !hasSession(with: mac) else {
            expectAlertedRequest(atUnixSeconds: now)
            return
        }
        let target = WidgetLaunchTarget.host(WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac.publicKeyHex))
        _ = await handleIncomingSurfaceTarget(target, source: .alert)
    }

    func handleLocalSessionNoticeAction(_ action: AlertAction, questionID: UUID?) {
        guard action != .open,
              let questionID,
              let activeHostKey = activeConnectedHostPublicKeyHex
        else {
            return
        }
        alerts.pendingAlertAction = PendingAlertAction(
            macKeyHex: activeHostKey,
            source: .localNotice(questionID),
            action: action,
            expiresAt: .now + ClientAlerts.pendingActionTTL
        )
        performPendingAlertActionIfReady()
    }

    func performPendingAlertActionIfReady() {
        guard let pending = alerts.pendingAlertAction else { return }
        guard pending.expiresAt >= .now else {
            alerts.pendingAlertAction = nil
            return
        }
        guard connectionState.isConnected,
              !faceIDLockController.shouldBlockVideoFrames,
              activeConnectedHostPublicKeyHex == pending.macKeyHex
        else { return }

        if let card = approvalCard, card.phase == .asking, card.id == pending.source.correlationID {
            performPendingApprovalCardAction(pending.action, cardID: card.id)
            return
        }
        if matchesCorrelatedPasswordPrompt(pending.source) {
            performPendingPasswordPromptAction(pending.action)
            return
        }
        if case let .localNotice(questionID) = pending.source, sessionQuestion != questionID {
            alerts.pendingAlertAction = nil
        }
    }

    private func matchesCorrelatedPasswordPrompt(_ source: PendingAlertSource) -> Bool {
        guard screenState.macPrompt?.supportsBiometricPasswordFill == true else {
            return false
        }
        switch source {
        case let .remoteAlert(alertID):
            return passwordFillState.hostState?.activeAlertID == alertID
        case let .localNotice(questionID):
            return screenState.passwordPromptNoticeID == questionID
        }
    }

    private func performPendingApprovalCardAction(_ action: AlertAction, cardID: UUID) {
        alerts.pendingAlertAction = nil
        switch action {
        case .allow:
            openApproval(cardID, closingPages: true)
        case .deny:
            Task { await denyFromAlert(cardID) }
        case .open:
            break
        }
    }

    private func performPendingPasswordPromptAction(_ action: AlertAction) {
        switch action {
        case .allow:
            guard isSceneActive else { return }
            alerts.pendingAlertAction = nil
            screenState.isMacPromptNoticeVisible = true
            triggerSurfaceLaunchSheetDismissal(keepsPlanPage: false, keepsPhotos: true)
        case .deny:
            guard isEffectiveInputEnabled,
                  inputBlockReason == nil,
                  isWorkspaceFocused,
                  readyInputSurfaceRevision != nil
            else { return }
            if enqueueInputEvents([
                .key(scancode: MacKeycodeMap.escape, isDown: true, modifiers: []),
                .key(scancode: MacKeycodeMap.escape, isDown: false, modifiers: [])
            ]) != nil {
                alerts.pendingAlertAction = nil
            }
        case .open:
            alerts.pendingAlertAction = nil
        }
    }

    func expectAlertedRequest(atUnixSeconds now: UInt64 = UInt64(Date().timeIntervalSince1970)) {
        guard let (mac, alert) = alerts.awaited, hasSession(with: mac) else {
            return
        }
        alerts.awaited = nil
        guard !alert.isLongOver(atUnixSeconds: now) else {
            return
        }
        performPendingAlertActionIfReady()
        let earlier = approvals.arrivals
        let token = activeSessionToken
        let tap = alerts.tapID
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.alerts.timeToArrive ?? .zero)
            guard let self,
                  self.activeSessionToken == token,
                  self.alerts.tapID == tap,
                  self.hasSession(with: mac)
            else {
                return
            }
            let hasMatchingPrompt = self.screenState.macPrompt?.supportsBiometricPasswordFill == true
                && self.passwordFillState.hostState?.activeAlertID == alert.id
            let hasMatchingCard = self.approvalCard?.id == alert.id
            let hasNewArrival = self.approvals.arrivals != earlier
            if !hasMatchingCard, !hasMatchingPrompt {
                if self.alerts.pendingAlertAction?.source == .remoteAlert(alert.id) {
                    self.alerts.pendingAlertAction = nil
                }
                if !hasNewArrival, self.approvalCard == nil, self.screenState.macPrompt == nil {
                    self.sayThatRequestIsOver(of: mac)
                }
            }
        }
    }

    private func sayThatRequestIsOver(of mac: PairedHostRecord) {
        let sentence: LocalizedStringResource = "The request of \(mac.hostName) is over."
        if connectionState.isConnected {
            displayFocusState.surfaceNoticeBanner = sentence
        } else {
            lastErrorMessage = sentence
        }
    }

    private var alertSeals: [(mac: PairedHostRecord, seal: ApprovalAlertSeal)] {
        guard let identity = try? identityStore.loadExistingStaticKey() else {
            return []
        }
        return pairedHosts.compactMap { mac in
            guard let key = try? mac.noisePublicKey(),
                  let seal = try? ApprovalAlertSeal(client: identity, host: key)
            else {
                return nil
            }
            return (mac, seal)
        }
    }
}
