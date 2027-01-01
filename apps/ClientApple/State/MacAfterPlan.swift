import Foundation
import NetworkAdapters
import TransportCore

struct MacAfterPlan: Equatable, Sendable {
    let publicKeyHex: String
    let target: MacTarget
    let route: TransportRoute?
    let lockGeneration: UInt64
}

struct MacProof: Equatable, Sendable {
    let route: TransportRoute
    let latencyMs: Int

    var line: LocalizedStringResource {
        switch route {
        case .localNetwork: "Answers in \(latencyMs) ms on this Wi-Fi"
        case .tailnet: "Answers in \(latencyMs) ms with Tailscale"
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel: "Answers in \(latencyMs) ms with Cloudflare"
        }
    }
}

enum PlanPageIntro: Equatable, Sendable {
    case paired(macName: String)
    case oneStepLeft(macName: String)
    case facts

    init(mac: PairedHostRecord?, details: PlanDetails) {
        guard let mac else {
            self = .facts
            return
        }
        self = switch details {
        case .none, .unanswered, .ended:
            mac.introAfterPairing(isNewPlan: details == .none || details == .unanswered)
        case .trial, .yearly, .paymentFailed, .once:
            .facts
        }
    }
}

extension PairedHostRecord {
    var hadSession: Bool {
        (lastConnectedAtUnixSeconds ?? pairedAtUnixSeconds) > pairedAtUnixSeconds
    }

    fileprivate func introAfterPairing(isNewPlan: Bool) -> PlanPageIntro {
        guard hadSession else {
            return .paired(macName: hostName)
        }
        return isNewPlan ? .oneStepLeft(macName: hostName) : .facts
    }
}

extension WorkspaceStore {
    var macAfterPlan: PairedHostRecord? {
        guard let wish = payment.macAfterPlan, wish.lockGeneration == faceIDLockController.lockGeneration else {
            return nil
        }
        return pairedHosts.first { $0.publicKeyHex == wish.publicKeyHex }
    }

    func rememberMacAfterPlan(_ mac: PairedHostRecord, token: UUID) {
        let wanted = firstScreen.wanted.flatMap { $0.connectToken == token ? $0.target : nil }
        let attempt = pendingConnectAttempt.flatMap { $0.token == token ? $0 : nil }
        payment.macAfterPlan = MacAfterPlan(
            publicKeyHex: mac.publicKeyHex,
            target: wanted ?? .desktop,
            route: attempt?.chosenRoute,
            lockGeneration: faceIDLockController.lockGeneration
        )
    }

    func rememberMacWithoutPlan() {
        let publicKeyHex = pendingConnectAttempt?.hostPublicKeyHex
            ?? activeConnectedHostPublicKeyHex
            ?? failoverTargetHost?.publicKeyHex
        if let mac = pairedHosts.first(where: { $0.publicKeyHex == publicKeyHex }) {
            rememberMacAfterPlan(mac, token: pendingConnectAttempt?.token ?? activeSessionToken)
        }
    }

    func forgetMacAfterPlan() {
        if planAccess == .needsPlan, !entitlementSnapshot.hasPendingPurchase {
            payment.macAfterPlan = nil
        }
    }

    func replacePlanPage() {
        if isPlanPagePresented {
            isPlanPagePresented = false
            payment.macAfterPlan = nil
        }
    }

    func openMacAfterPlan() {
        guard let wish = payment.macAfterPlan, planAccess == .open,
              !isPlanPagePresented, !payment.isBuying, isSceneActive
        else {
            return
        }
        let mac = macAfterPlan
        payment.macAfterPlan = nil
        guard let mac, !faceIDLockController.shouldBlockVideoFrames,
              operationState == .idle, !connectionState.isConnected, !hasOpenPage
        else {
            return
        }
        openMac(mac, at: wish.target, over: wish.route)
    }

    var wayAfterPairing: MacWay? {
        switch payment.proof?.route {
        case .localNetwork: .wifi
        case .tailnet: .tailscale
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel: nil
        case nil: macAfterPlan?.isOnlyLocal == true ? .wifi : nil
        }
    }

    func proveMacAfterPlan() async {
        payment.proof = nil
        if let mac = macAfterPlan {
            payment.proof = await proof(of: mac)
        }
    }

    func proof(of mac: PairedHostRecord) async -> MacProof? {
        let probe = await answer(of: mac)
        guard let route = probe.reachable, let latency = probe.latencyMs else {
            return nil
        }
        return MacProof(route: route, latencyMs: latency)
    }
}
