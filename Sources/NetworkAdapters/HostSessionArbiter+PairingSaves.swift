import CryptoNoise

extension HostSessionArbiter {
    func setPairingRollbackObserverForTesting(
        _ observer: (@Sendable (NoisePublicKey) async -> Void)?
    ) {
        pairingRollbackObserver = observer
    }

    func notifyPairingRollbackCompleted(for publicKey: NoisePublicKey) async {
        await pairingRollbackObserver?(publicKey)
    }
}
