import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing

@Suite("Approval Alert Seal Tests")
struct ApprovalAlertSealTests {
    private let mac = NoisePrivateKey()
    private let phone = NoisePrivateKey()
    private let alert = ApprovalAlert(id: UUID(), endsAtUnixSeconds: 1_900_000_000)

    @Test("Only the phone of the Pairing opens an alert of its Mac [control:alert-seal]")
    func onlyThePairedPhoneOpensIt() throws {
        let sealed = try #require(ApprovalAlertSeal(host: mac, client: phone.publicKey).seal(alert))

        #expect(try ApprovalAlertSeal(client: phone, host: mac.publicKey).open(sealed.sealed) == alert)
        #expect(try ApprovalAlertSeal(client: NoisePrivateKey(), host: mac.publicKey).open(sealed.sealed) == nil)
        #expect(try ApprovalAlertSeal(client: phone, host: NoisePrivateKey().publicKey).open(sealed.sealed) == nil)
        for index in sealed.sealed.indices {
            var damaged = sealed.sealed
            damaged[index] ^= 1
            #expect(try ApprovalAlertSeal(client: phone, host: mac.publicKey).open(damaged) == nil)
        }
        #expect(try ApprovalAlertSeal(client: phone, host: mac.publicKey).open(Data()) == nil)
    }

    @Test("The secret and both public keys of a Pairing give its address [control:alert-key]")
    func pairingGivesItsAddress() throws {
        let host = try NoisePrivateKey(rawBytes: Data(1 ... 32))
        let client = try NoisePrivateKey(rawBytes: Data(33 ... 64))
        let address = Data([33, 48, 203, 1, 0, 226, 171, 249, 183, 65, 82, 145, 186, 210, 103, 144])

        #expect(try ApprovalAlertSeal(host: host, client: client.publicKey).address == address)
        #expect(try ApprovalAlertSeal(client: client, host: host.publicKey).address == address)
    }

    @Test("A record has one size, a new look each time and nothing to read [control:alert-record]")
    func recordHasNothingToRead() throws {
        let seal = try ApprovalAlertSeal(host: mac, client: phone.publicKey)
        let first = try #require(seal.seal(alert))
        let second = try #require(seal.seal(alert))

        #expect(first.sealed.count == ApprovalAlert.byteCount + 28)
        #expect(first.sealed != second.sealed)
        #expect(first.recordID != second.recordID)
        #expect(first.recordID != alert.id)
        #expect(first.address.count == 16)
        #expect(try first.address == ApprovalAlertSeal(client: phone, host: mac.publicKey).address)
        #expect(first.address != mac.publicKey.rawBytes.prefix(16))
        #expect(first.address != phone.publicKey.rawBytes.prefix(16))
        #expect(try first.address != ApprovalAlertSeal(host: mac, client: NoisePrivateKey().publicKey).address)
    }

    @Test("An alert keeps its bytes and ends at its second [control:alert-wire]")
    func alertKeepsItsBytes() throws {
        let id = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
        let alert = ApprovalAlert(id: id, endsAtUnixSeconds: 258)
        #expect(alert.encode() == Data([1] + Array(1 ... 16) + [0, 0, 0, 0, 0, 0, 1, 2]))
        #expect(try ApprovalAlert.decode(alert.encode()) == alert)
        #expect(throws: ProtocolError.self) { _ = try ApprovalAlert.decode(alert.encode() + Data([0])) }
        #expect(throws: ProtocolError.self) { _ = try ApprovalAlert.decode(Data([2]) + alert.encode().dropFirst()) }
        #expect(!alert.isLongOver(atUnixSeconds: 0))
        #expect(!alert.isLongOver(atUnixSeconds: 558))
        #expect(alert.isLongOver(atUnixSeconds: 559))
        #expect(!ApprovalAlert(id: UUID(), endsAtUnixSeconds: .max).isLongOver(atUnixSeconds: .max))
    }
}
