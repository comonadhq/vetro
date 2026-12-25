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
    var timeToArrive = Duration.seconds(3)
    var awaited: (mac: PairedHostRecord, alert: ApprovalAlert)?
    var addresses: [Data] = []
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
        preferences.set(isOn, forKey: Self.key)
    }

    var block: FunctionBlock? {
        switch receiver.route {
        case .ready: nil
        case .notInThisBuild: .alertsNotReady
        case .noAccount: .noCloudAccount
        }
    }
}

extension WorkspaceStore {
    func setAlerts(_ isOn: Bool) async {
        alerts.generation += 1
        alerts.isWanted = isOn
        let generation = alerts.generation
        guard isOn else {
            alerts.turn(false)
            alerts.isDenied = false
            alerts.addresses = []
            await alerts.receiver.turnOff()
            return
        }
        let addresses = alertSeals.map(\.seal.address)
        alerts.addresses = addresses
        let permission = await alerts.receiver.turnOn(addresses: addresses)
        guard generation == alerts.generation else {
            if !alerts.isWanted {
                await alerts.receiver.turnOff()
            }
            return
        }
        alerts.turn(permission == .allowed)
        alerts.addresses = permission == .allowed ? addresses : []
        alerts.isDenied = permission == .denied
    }

    func refreshAlerts() {
        guard alerts.isOn, alerts.receiver.route == .ready,
              alertSeals.map(\.seal.address) != alerts.addresses
        else {
            return
        }
        Task { await setAlerts(true) }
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
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.alerts.timeToArrive ?? .zero)
            if let self, self.hasSession(with: mac), self.approvals.arrivals == earlier, self.approvalCard == nil {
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
        guard let identity = try? identityStore.loadOrCreateStaticKey() else {
            return []
        }
        return pairedHosts.compactMap { mac in
            guard let key = try? mac.noisePublicKey(),
                  let seal = try? ApprovalAlertSeal(client: identity.key, host: key)
            else {
                return nil
            }
            return (mac, seal)
        }
    }
}
