import CoreProtocol
import Foundation
import TransportCore

struct ClientBiometricReconfirmRuntime {
    var timeoutTask: Task<Void, Never>?
}

struct ClientBiometricReconfirmState: Equatable, Sendable {
    var activeRequestID: UUID?
    var activeRequestSessionToken: UUID?
    var isWaitingForMac = false
    var endsAt: ContinuousClock.Instant?
    var noticeMessage: LocalizedStringResource? { didSet { noticeCount += 1 } }
    private(set) var noticeCount = 0
    var isFailureNotice = false
}

extension WorkspaceStore {
    var activeConnectedHostRecord: PairedHostRecord? {
        guard let activeHex = activeConnectedHostPublicKeyHex else {
            return nil
        }
        return pairedHosts.first { $0.publicKeyHex == activeHex }
    }

    var activePairingBiometricBinding: PairingBiometricBinding {
        activeConnectedHostRecord?.biometricBinding ?? .none
    }

    var canOfferBiometricReconfirm: Bool {
        needsBiometricReconfirm && !isMacLocked
    }

    var needsBiometricReconfirm: Bool {
        guard connectionState.isConnected,
              !faceIDLockController.shouldBlockVideoFrames,
              negotiatedProtocolFeatures?.contains(.biometricReconfirm) == true,
              !biometricReconfirmState.isWaitingForMac,
              macUnlockAuthenticator.isBiometryAvailable
        else {
            return false
        }
        let biometrics = pairingBiometrics
        return biometrics == .changed || biometrics == .neverSaved
    }

    func dismissBiometricReconfirmNotice() {
        biometricReconfirmState.noticeMessage = nil
        biometricReconfirmState.isFailureNotice = false
    }

    func migrateLegacyBiometricBindingIfNeeded() async {
        guard macUnlockAuthenticator.usesBiometricTokenStore,
              let record = activeConnectedHostRecord,
              case let .legacyStateHash(paired) = record.biometricBinding,
              let current = macUnlockAuthenticator.biometricState(),
              current == paired,
              macUnlockAuthenticator.enrollBiometricToken(forHostPublicKeyHex: record.publicKeyHex) else {
            return
        }
        let updated = try? await hostStore.updateBiometricBinding(
            publicKeyHex: record.publicKeyHex,
            binding: .currentSetToken(stateHash: current)
        )
        guard updated != nil else {
            macUnlockAuthenticator.deleteBiometricToken(forHostPublicKeyHex: record.publicKeyHex)
            return
        }
        await loadPairedHosts()
    }

    func refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex hostPublicKeyHex: String?) async {
        guard let hostPublicKeyHex,
              let record = pairedHosts.first(where: { $0.publicKeyHex == hostPublicKeyHex }),
              case let .currentSetToken(savedHash) = record.biometricBinding,
              let currentHash = macUnlockAuthenticator.biometricState(),
              savedHash != currentHash,
              let updated = try? await hostStore.updateBiometricBinding(
                  publicKeyHex: hostPublicKeyHex,
                  binding: .currentSetToken(stateHash: currentHash)
              ) else {
            return
        }
        if let index = pairedHosts.firstIndex(where: { $0.publicKeyHex == hostPublicKeyHex }) {
            pairedHosts[index] = updated
        }
    }

    @discardableResult
    func requestBiometricReconfirm() async -> UUID? {
        guard canOfferBiometricReconfirm,
              isSceneActive,
              !macUnlockState.isInProgress,
              !passwordFillState.isInProgress,
              !isApprovalPromptOpen,
              !isCheckingWindowButton
        else {
            return nil
        }
        let requestID = UUID()
        biometricReconfirmState.activeRequestID = requestID
        biometricReconfirmState.activeRequestSessionToken = activeSessionToken
        biometricReconfirmState.isWaitingForMac = true
        biometricReconfirmState.endsAt = .now + .seconds(Int64(BiometricReconfirmMessage.promptLifetimeSeconds))
        biometricReconfirmState.noticeMessage = nil
        biometricReconfirmState.isFailureNotice = false
        dismissMacUnlockNotice()
        dismissPasswordFillNotice()
        scheduleBiometricReconfirmTimeout(for: requestID, sessionToken: activeSessionToken)
        await sendControlMessage(.biometricReconfirm(.request(requestID: requestID)))
        return requestID
    }

    func cancelBiometricReconfirm() async {
        await enqueueBiometricReconfirmCancel(clearNotice: false)?.value
    }

    @discardableResult
    func enqueueBiometricReconfirmCancel(clearNotice: Bool) -> Task<Void, Never>? {
        let requestID = biometricReconfirmState.activeRequestID
        let sessionToken = biometricReconfirmState.activeRequestSessionToken
        clearPendingBiometricReconfirm(clearNotice: clearNotice)
        guard let requestID,
              let sessionToken,
              activeSessionToken == sessionToken,
              let transport = activeTransport,
              let payload = try? ControlMessage.biometricReconfirm(.cancel(requestID: requestID)).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return nil
        }
        return enqueueOrderedFrames([.control(frame) { _ in }], transport: transport, token: sessionToken)
    }

    func handleIncomingBiometricReconfirm(_ message: BiometricReconfirmMessage, token: UUID) async {
        guard activeSessionToken == token, case let .result(requestID, status) = message,
              biometricReconfirmState.activeRequestSessionToken == token,
              biometricReconfirmState.activeRequestID == requestID,
              biometricReconfirmState.isWaitingForMac
        else {
            return
        }
        clearPendingBiometricReconfirm(clearNotice: false)
        guard status == .approved else {
            biometricReconfirmState.noticeMessage = Self.biometricReconfirmNotice(for: status)
            biometricReconfirmState.isFailureNotice = true
            return
        }
        let enrolled = await enrollReconfirmedBiometricBinding()
        guard enrolled else {
            biometricReconfirmState.noticeMessage = "Vetro could not save biometric confirmation. Try again."
            biometricReconfirmState.isFailureNotice = true
            return
        }
        readApprovalBiometrics()
        biometricReconfirmState.noticeMessage = Self.biometricReconfirmNotice(for: .approved)
        biometricReconfirmState.isFailureNotice = false
    }

    func clearPendingBiometricReconfirm(clearNotice: Bool) {
        biometricReconfirmRuntime.timeoutTask?.cancel()
        biometricReconfirmRuntime.timeoutTask = nil
        biometricReconfirmState.activeRequestID = nil
        biometricReconfirmState.activeRequestSessionToken = nil
        biometricReconfirmState.isWaitingForMac = false
        biometricReconfirmState.endsAt = nil
        if clearNotice {
            biometricReconfirmState.noticeMessage = nil
            biometricReconfirmState.isFailureNotice = false
        }
    }

    func resetBiometricReconfirmStateForSessionEnd() {
        clearPendingBiometricReconfirm(clearNotice: true)
    }

    private func enrollReconfirmedBiometricBinding() async -> Bool {
        guard let hostPublicKeyHex = activeConnectedHostPublicKeyHex else {
            return false
        }
        let nextBinding: PairingBiometricBinding
        if macUnlockAuthenticator.usesBiometricTokenStore {
            guard let stateHash = macUnlockAuthenticator.biometricState(),
                  macUnlockAuthenticator.enrollBiometricToken(forHostPublicKeyHex: hostPublicKeyHex)
            else {
                return false
            }
            nextBinding = .currentSetToken(stateHash: stateHash)
        } else {
            guard let stateHash = macUnlockAuthenticator.biometricState() else {
                return false
            }
            nextBinding = .legacyStateHash(stateHash)
        }
        let updated = try? await hostStore.updateBiometricBinding(
            publicKeyHex: hostPublicKeyHex,
            binding: nextBinding
        )
        guard updated != nil else {
            if nextBinding.isCurrentSetToken {
                macUnlockAuthenticator.deleteBiometricToken(forHostPublicKeyHex: hostPublicKeyHex)
            }
            return false
        }
        await loadPairedHosts()
        return true
    }

    private func scheduleBiometricReconfirmTimeout(for requestID: UUID, sessionToken: UUID?) {
        biometricReconfirmRuntime.timeoutTask?.cancel()
        let timeout = Duration.seconds(Int64(BiometricReconfirmMessage.promptLifetimeSeconds) + 5)
        biometricReconfirmRuntime.timeoutTask = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self,
                  !Task.isCancelled,
                  self.biometricReconfirmState.activeRequestID == requestID,
                  self.biometricReconfirmState.activeRequestSessionToken == sessionToken,
                  self.biometricReconfirmState.isWaitingForMac
            else {
                return
            }
            self.clearPendingBiometricReconfirm(clearNotice: false)
            self.biometricReconfirmState.noticeMessage = Self.biometricReconfirmNotice(for: .expired)
            self.biometricReconfirmState.isFailureNotice = true
        }
    }

    static func biometricReconfirmNotice(for status: BiometricReconfirmStatus) -> LocalizedStringResource {
        switch status {
        case .approved:
            "Face ID or Touch ID confirmed for this Mac."
        case .denied:
            "Confirmation was declined on the Mac."
        case .expired:
            "Confirmation on the Mac expired. Try again."
        case .refusedScreenLocked:
            "Unlock the Mac first to confirm Face ID or Touch ID."
        case .refusedRateLimited:
            "Too many confirmation attempts. Wait a minute and try again."
        case .refusedNotPaired:
            "This Mac no longer recognizes this device. Pair it again."
        case .refusedPending:
            "A confirmation window is already open on the Mac."
        }
    }
}
