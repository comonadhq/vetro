import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI

@MainActor
struct ClientAlerts {
    private static let key = "uk.co.comonad.vetro.client.approvalAlerts"

    private let preferences: any ClientPreferenceBackend
    var receiver: any ApprovalAlertReceiving
    var isDenied = false
    var isUnavailable = false
    var timeToArrive = Duration.seconds(3)
    var awaited: (mac: PairedHostRecord, alert: ApprovalAlert)?
    var pendingTap: (sealed: Data, date: Date)?
    var tapID = UUID()
    var addresses: [Data] = []
    var hasLoadedPairings = false
    var generation = 0
    var isWanted = false
    private(set) var isOn: Bool

    init(
        receiver: any ApprovalAlertReceiving = NoAlertReceiver(),
        preferences: any ClientPreferenceBackend = UserDefaultsClientPreferenceBackend()
    ) {
        self.receiver = receiver
        self.preferences = preferences
        isOn = preferences.bool(forKey: Self.key)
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

    func receiveAlert(_ sealed: Data, date: Date, tapped: Bool) async -> Bool {
        guard alerts.isOn, sealed.count == CloudAlert.sealedByteCount else { return false }
        if tapped { alerts.forgetTap() }
        let tapID = alerts.tapID
        if pairedHosts.isEmpty, !alerts.hasLoadedPairings { await loadPairedHosts() }
        guard alerts.isOn, !tapped || alerts.tapID == tapID else { return false }
        let seals = alertSeals
        guard alerts.hasLoadedPairings || !pairedHosts.isEmpty, seals.count == pairedHosts.count else {
            if tapped { alerts.pendingTap = (sealed, date) }
            return false
        }
        guard let (mac, alert) = seals.lazy.compactMap({ mac, seal in
            seal.open(sealed).map { (mac, $0) }
        }).first else {
            return false
        }
        let inserted = history.record(.alert, reference: alert.id, at: date)
        let now = UInt64(Date.now.timeIntervalSince1970)
        if tapped { await openAlert(alert, mac: mac, atUnixSeconds: now) }
        return inserted && !alert.isLongOver(atUnixSeconds: now)
    }

    func retryAlertTap() async {
        guard let tap = alerts.pendingTap, alerts.isOn else { return }
        _ = await receiveAlert(tap.sealed, date: tap.date, tapped: true)
    }

    func openAlert(_ sealed: Data, atUnixSeconds now: UInt64 = UInt64(Date().timeIntervalSince1970)) async {
        if pairedHosts.isEmpty {
            await loadPairedHosts()
        }
        guard let (mac, alert) = alertSeals.lazy.compactMap({ mac, seal in
            seal.open(sealed).map { (mac, $0) }
        }).first else {
            return
        }
        await openAlert(alert, mac: mac, atUnixSeconds: now)
    }

    private func openAlert(_ alert: ApprovalAlert, mac: PairedHostRecord, atUnixSeconds now: UInt64) async {
        alerts.forgetTap()
        guard !alert.isLongOver(atUnixSeconds: now) else {
            sayThatRequestIsOver(of: mac)
            return
        }
        alerts.awaited = (mac, alert)
        guard !hasSession(with: mac) else {
            expectAlertedRequest(atUnixSeconds: now)
            return
        }
        let target = WidgetLaunchTarget.host(WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac.publicKeyHex))
        _ = await handleIncomingSurfaceTarget(target, source: .alert)
    }

    func expectAlertedRequest(atUnixSeconds now: UInt64 = UInt64(Date().timeIntervalSince1970)) {
        guard let (mac, alert) = alerts.awaited, hasSession(with: mac) else {
            return
        }
        alerts.awaited = nil
        guard !alert.isLongOver(atUnixSeconds: now) else {
            return
        }
        let earlier = approvals.arrivals
        let token = activeSessionToken
        let tap = alerts.tapID
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.alerts.timeToArrive ?? .zero)
            if let self, self.activeSessionToken == token, self.alerts.tapID == tap, self.hasSession(with: mac),
               self.approvals.arrivals == earlier, self.approvalCard == nil {
                self.sayThatRequestIsOver(of: mac)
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
