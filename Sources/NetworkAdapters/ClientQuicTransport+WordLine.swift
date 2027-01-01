import CoreProtocol
import CryptoNoise
import Foundation
import Network

extension ClientQuicTransport {
    func openWordLine(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval,
        timing: WordLineTiming = WordLineTiming()
    ) async throws(NetworkAdapterError) -> WordLine<PhoneWords, MacEar> {
        let deadline = deadlineFromNow(seconds: max(0.05, timeoutSeconds))
        let lifetime = CompositeSocketLifetime()
        do throws(NetworkAdapterError) {
            let link = try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                let channel = try await openIsolatedPowerStreamChannel(to: endpoint, lifetime: lifetime)
                let session = try await completeShortHandshake(.words, hostPublicKey: hostPublicKey, on: channel)
                return WordLineLink<PhoneWords, MacEar>(channel: channel, transport: session, timing: timing)
            }
            let running = Task { await link.run() }
            return WordLine(
                next: { await link.next() },
                send: { await link.send($0) },
                close: { last in
                    await link.close(saying: last)
                    await running.value
                }
            )
        } catch {
            if error == .noise(.authenticationFailed) {
                try await checkOlderHostQuickPowerSupport(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    deadline: deadline
                )
            }
            throw error
        }
    }
}
