import Foundation

public enum NoiseError: Error, Equatable, Sendable {
    case invalidKeyLength(expected: Int, actual: Int)
    case invalidPskLength(expected: Int, actual: Int)
    case invalidHexString
    case invalidBase64URL
    case nonceExhausted
    case authenticationFailed
    case invalidHandshakeState
    case handshakeAlreadyComplete
    case handshakeIncomplete
    case messageTooShort(expectedAtLeast: Int, actual: Int)
    case messageTooLarge(maxBytes: Int, actual: Int)
    case missingPreSharedKey
    case unexpectedPreSharedKey
    case keyAgreementFailed
    case missingRemoteStaticKey
    case invalidPairingPayload(String)
    case unsupportedPairingVersion(Int)
    case pairingExpired
}
