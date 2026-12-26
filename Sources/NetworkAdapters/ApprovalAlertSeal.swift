import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation

public struct SealedAlert: Equatable, Sendable {
    public let recordID: UUID
    public let address: Data
    public let sealed: Data

    public init(recordID: UUID, address: Data, sealed: Data) {
        self.recordID = recordID
        self.address = address
        self.sealed = sealed
    }
}

public struct ApprovalAlertSeal: Sendable {
    public static let addressByteCount = 16
    private static let keyLabel = Data("vetro-approval-alert-key-v1".utf8)
    private static let addressLabel = Data("vetro-approval-alert-address-v1".utf8)

    private let key: SymmetricKey
    public let address: Data

    public init(host: NoisePrivateKey, client: NoisePublicKey) throws(NoiseError) {
        try self.init(own: host, other: client, pair: host.publicKey.rawBytes + client.rawBytes)
    }

    public init(client: NoisePrivateKey, host: NoisePublicKey) throws(NoiseError) {
        try self.init(own: client, other: host, pair: host.rawBytes + client.publicKey.rawBytes)
    }

    private init(own: NoisePrivateKey, other: NoisePublicKey, pair: Data) throws(NoiseError) {
        key = try own.derivedKey(with: other, salt: pair, label: Self.keyLabel, byteCount: 32)
        address = try own.derivedKey(
            with: other, salt: pair, label: Self.addressLabel, byteCount: Self.addressByteCount
        ).withUnsafeBytes { Data($0) }
    }

    public func seal(_ alert: ApprovalAlert, recordID: UUID = UUID()) -> SealedAlert? {
        guard let box = try? ChaChaPoly.seal(alert.encode(), using: key, authenticating: address) else {
            return nil
        }
        return SealedAlert(recordID: recordID, address: address, sealed: box.combined)
    }

    public func open(_ sealed: Data) -> ApprovalAlert? {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let data = try? ChaChaPoly.open(box, using: key, authenticating: address)
        else {
            return nil
        }
        return try? ApprovalAlert.decode(data)
    }
}
