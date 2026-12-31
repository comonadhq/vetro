import Foundation

enum MacActionBiometricPolicy: String, CaseIterable, Equatable, Sendable {
    case oncePerSession
    case off
    case everyAction

    var title: LocalizedStringResource {
        switch self {
        case .oncePerSession: "Once per Session"
        case .off: "Off"
        case .everyAction: "Every Action"
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .oncePerSession:
            "Unlocking Vetro counts. Otherwise Face ID or Touch ID asks once until you leave Vetro."
        case .off:
            "One tap fills Mac passwords, approves dialogs, and unlocks your Mac while Vetro is open."
        case .everyAction:
            "Ask for Face ID or Touch ID before each Mac password fill, approval, or unlock."
        }
    }
}

enum SessionBiometricDecision: Equatable, Sendable {
    case proceedWithoutPrompt
    case requireFreshPrompt
    case refused(PairingBiometrics)
}

struct SessionBiometricTrust: Equatable, Sendable {
    static let storageKey = "uk.co.comonad.vetro.client.macActionBiometricPolicy"

    var policy: MacActionBiometricPolicy
    private(set) var trustedLockGeneration: UInt64?

    init(policy: MacActionBiometricPolicy = .oncePerSession) {
        self.policy = policy
    }

    static func load(from defaults: UserDefaults?) -> Self {
        guard let raw = defaults?.string(forKey: storageKey),
              let saved = MacActionBiometricPolicy(rawValue: raw)
        else {
            return Self()
        }
        return Self(policy: saved)
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(policy.rawValue, forKey: Self.storageKey)
    }

    mutating func grant(lockGeneration: UInt64) {
        trustedLockGeneration = lockGeneration
    }

    mutating func revoke() {
        trustedLockGeneration = nil
    }

    func hasForegroundTrust(for lockGeneration: UInt64) -> Bool {
        trustedLockGeneration == lockGeneration
    }

    func decide(
        pairingBiometrics: PairingBiometrics,
        currentLockGeneration: UInt64
    ) -> SessionBiometricDecision {
        switch pairingBiometrics {
        case .same:
            switch policy {
            case .off:
                .proceedWithoutPrompt
            case .oncePerSession:
                hasForegroundTrust(for: currentLockGeneration)
                    ? .proceedWithoutPrompt
                    : .requireFreshPrompt
            case .everyAction:
                .requireFreshPrompt
            }
        case .needsTokenVerification:
            .requireFreshPrompt
        case .changed, .unavailable, .neverSaved:
            .refused(pairingBiometrics)
        }
    }
}

extension WorkspaceStore {
    var macActionBiometricPolicy: MacActionBiometricPolicy {
        sessionBiometricTrust.policy
    }

    var biometricDecisionForMacAction: SessionBiometricDecision {
        sessionBiometricTrust.decide(
            pairingBiometrics: pairingBiometrics,
            currentLockGeneration: faceIDLockController.lockGeneration
        )
    }

    var needsBiometricCheckForMacAction: Bool {
        biometricDecisionForMacAction == .requireFreshPrompt
    }

    func setMacActionBiometricPolicy(_ policy: MacActionBiometricPolicy) {
        guard sessionBiometricTrust.policy != policy else {
            return
        }
        sessionBiometricTrust.policy = policy
        if policy == .everyAction {
            sessionBiometricTrust.revoke()
        }
        sessionBiometricTrust.save(to: productivityConfig.toolbarDefaults)
        readApprovalBiometrics()
    }

    func grantForegroundBiometricTrust() {
        sessionBiometricTrust.grant(lockGeneration: faceIDLockController.lockGeneration)
    }

    func revokeForegroundBiometricTrust() {
        sessionBiometricTrust.revoke()
        ask.checkedAt = nil
    }
}
