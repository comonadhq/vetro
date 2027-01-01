import Foundation

struct PrivacyRuntime {
    static let coverKey = "uk.co.comonad.vetro.client.privacyCover"
    static let longestPictureWait = Duration.milliseconds(900)

    var cover: CoverStrength?
    var settleTask: Task<Void, Never>?
    var lookPause = Duration.milliseconds(250)
}

extension WorkspaceStore {
    func loadPrivacyChoice() {
        let defaults = productivityConfig.toolbarDefaults
        privacy.cover = defaults?.string(forKey: PrivacyRuntime.coverKey).flatMap(CoverStrength.init)
        jobs.confirmation = WindowButtonConfirmation(
            preferences: defaults === UserDefaults.standard
                ? UserDefaultsClientPreferenceBackend() : InMemoryClientPreferenceBackend()
        )
    }

    var privacyChoice: PrivacyChoice {
        PrivacyChoice(
            cover: privacy.cover,
            hasAppLock: faceIDLockController.isLockEnabled,
            actions: macActionBiometricPolicy,
            confirmsWindowButtons: jobs.confirmation.isOn
        )
    }

    @discardableResult
    func setPrivacy(_ next: PrivacyChoice) async -> Bool {
        let present = privacyChoice
        guard next != present else {
            return true
        }
        if next.isLower(than: present) || (next.hasAppLock && !present.hasAppLock) {
            guard await faceIDLockController.confirmPerson(reason: "Change the Privacy setting"),
                  privacyChoice == present
            else {
                return false
            }
        }
        if next.asksLessBeforeMacActions(than: present) {
            await checkPairingsAfterAnUpdate()
            guard privacyChoice == present else {
                return false
            }
            if let refusal = unknownPersonRefusal {
                faceIDLockController.refuse(refusal)
                return false
            }
        }
        guard next.hasAppLock == faceIDLockController.isLockEnabled
            || faceIDLockController.saveLockEnabled(next.hasAppLock)
        else {
            return false
        }
        if next.cover != present.cover {
            forgetHeldPicture()
        }
        privacy.cover = next.cover
        productivityConfig.toolbarDefaults?.set(next.cover.rawValue, forKey: PrivacyRuntime.coverKey)
        setMacActionBiometricPolicy(next.actions)
        if next.confirmsWindowButtons != jobs.confirmation.isOn {
            setWindowConfirmation(next.confirmsWindowButtons)
        }
        return true
    }

    private func checkPairingsAfterAnUpdate() async {
        for mac in pairedHosts where pairingBiometrics(of: mac) == .needsTokenVerification {
            let outcome = await macUnlockAuthenticator.checkPerson(
                forHostPublicKeyHex: mac.publicKeyHex,
                binding: mac.biometricBinding,
                reason: String(localized: "Change the Privacy setting")
            )
            guard outcome == .authenticated else {
                return
            }
            await refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: mac.publicKeyHex)
        }
    }

    private var unknownPersonRefusal: LocalizedStringResource? {
        if let open = activeConnectedHostRecord, let refusal = biometryRefusal(for: pairingBiometrics(of: open)) {
            return refusal
        }
        guard let mac = pairedHosts.first(where: { pairingBiometrics(of: $0) != .same }) else {
            return nil
        }
        return "First use Face ID or Touch ID for one action on \(mac.hostName). Then change this setting."
    }
}
