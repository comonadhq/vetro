import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization

typealias SelectedCiphertextSubmit = @Sendable (
    @escaping @Sendable (Data) -> NetworkAdapterError?
) -> NetworkAdapterError?

extension HostSessionWireChannel {
    func sendSelectedEncryptedFrame(
        _ performSelectionAndSubmit: @escaping SelectedCiphertextSubmit
    ) async throws(NetworkAdapterError) {
        let captured = Mutex<Data?>(nil)
        if let error = performSelectionAndSubmit({ ciphertext in
            captured.withLock { $0 = ciphertext }
            return nil
        }) {
            throw error
        }
        guard let ciphertext = captured.withLock({ $0 }) else {
            throw .connectionClosed
        }
        _ = try await sendEncryptedFrame(ciphertext, performAuthorizedSubmit: nil)
    }
}

public struct ControlSendAuthorization: Sendable {
    public typealias SelectedSubmitExecutor = @Sendable ((Bool) -> Void) -> Void

    public let isAuthorized: @Sendable () -> Bool
    public let performAuthorizedSubmit: @Sendable (() -> Void) -> Bool
    public let performSelectedSubmit: SelectedSubmitExecutor

    public init(
        isAuthorized: @escaping @Sendable () -> Bool,
        performAuthorizedSubmit: @escaping @Sendable (() -> Void) -> Bool,
        performSelectedSubmit: SelectedSubmitExecutor? = nil
    ) {
        self.isAuthorized = isAuthorized
        self.performAuthorizedSubmit = performAuthorizedSubmit
        if let performSelectedSubmit {
            self.performSelectedSubmit = performSelectedSubmit
        } else {
            self.performSelectedSubmit = { body in
                body(isAuthorized())
            }
        }
    }
}

final class SelectedCiphertextBox: Sendable {
    private struct State {
        var transport: TransportSession
        var selectedPrimary = false
        var didEncrypt = false
    }

    private let state: Mutex<State>

    init(transport: TransportSession) {
        state = Mutex(State(transport: transport))
    }

    func encrypt(_ frame: WireFrame, isPrimary: Bool) throws(NetworkAdapterError) -> Data {
        let encoded = frame.encode()
        return try state.withLock { current throws(NetworkAdapterError) in
            do throws(NoiseError) {
                let sealed = try current.transport.encrypt(encoded)
                current.selectedPrimary = isPrimary
                current.didEncrypt = true
                return sealed
            } catch {
                throw .noise(error)
            }
        }
    }

    func encryptedTransport() -> TransportSession? {
        state.withLock { $0.didEncrypt ? $0.transport : nil }
    }

    func didSelectPrimary() -> Bool {
        state.withLock { $0.selectedPrimary }
    }
}
