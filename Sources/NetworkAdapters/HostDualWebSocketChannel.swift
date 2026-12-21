import Foundation

final class DualWebSocketControlChannel: HostSessionWireChannel {
    private let stream: LoopbackWebSocketStream

    init(stream: LoopbackWebSocketStream) {
        self.stream = stream
    }

    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError) {
        try await stream.sendBinaryMessage(data)
    }

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        try await stream.readBinaryMessage(maxBytes: HandshakeConfirmation.maxConfirmationCiphertextBytes)
    }

    func sendEncryptedFrame(
        _ ciphertext: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        try await stream.sendBinaryMessageIfAuthorized(
            ciphertext,
            performAuthorizedSubmit: performAuthorizedSubmit
        )
    }

    func sendSelectedEncryptedFrame(
        _ performSelectionAndSubmit: @escaping SelectedCiphertextSubmit
    ) async throws(NetworkAdapterError) {
        try await stream.sendBinaryMessageSelected(performSelectionAndSubmit)
    }

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        try await stream.readBinaryMessage()
    }

    func readEncryptedFrame(maxCiphertextBytes: Int) async throws(NetworkAdapterError) -> Data {
        try await stream.readBinaryMessage(maxBytes: maxCiphertextBytes)
    }

    func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) async {
        await stream.setDisconnectHandler(handler)
    }

    func close() async {
        await stream.close()
    }

    func closeWithFinalFrame(_ ciphertext: Data) async {
        await stream.closeWithFinalFrame(ciphertext)
    }

    func closeGracefully() async {
        await stream.closeGracefully()
    }
}
