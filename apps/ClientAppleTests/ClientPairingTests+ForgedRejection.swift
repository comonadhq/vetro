import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension ClientPairingTests {
    @Test(
        "A forged rejection on the network does not stop the pairing over Tailscale [control:forged-rejection-next]",
        arguments: [
            HandshakeRejectionCode.peerPersistenceFailed,
            .manualVerificationDenied,
            .quickTunnelApprovalDenied
        ]
    )
    func forgedRejectionLeavesTheNextRoute(code: HandshakeRejectionCode) async throws {
        let transport = RecordingRouteTransport(
            failHosts: ["192.168.1.10": NetworkAdapterError.fromUnverifiedRejectionCode(code)]
        )
        let payload = try Self.payload(endpoints: ["lan://192.168.1.10:54321", studioTailnetEndpoint])

        _ = try await QRScannerAdapter().pairHost(
            request: .qr(payload),
            context: Self.tailnetPairingContext(transport: transport)
        )

        #expect(await transport.pairAttempts == [
            RecordingRouteTransport.DialAttempt(host: "192.168.1.10", port: 54321),
            RecordingRouteTransport.DialAttempt(host: "100.80.0.10", port: 54321)
        ])
    }

    @Test(
        "A forged answer at the first address of a name leaves the second one [control:forged-first-address]",
        arguments: [
            NetworkAdapterError.unverifiedHandshakeRejection(.manualVerificationDenied),
            .pairingTokenReplayed,
            .noise(.authenticationFailed)
        ]
    )
    func forgedAnswerLeavesTheNextAddressOfAName(answer: NetworkAdapterError) async throws {
        let transport = RecordingRouteTransport(failHosts: ["192.168.1.99": answer])

        _ = try await QRScannerAdapter().pairHost(
            request: .qr(Self.payload(endpoints: ["lan://studio.local:54321"])),
            context: Self.tailnetPairingContext(
                transport: transport,
                hostAddressResolver: { _ in ["192.168.1.99", "192.168.1.44"] }
            )
        )

        #expect(await transport.pairAttempts == [
            RecordingRouteTransport.DialAttempt(host: "192.168.1.99", port: 54321),
            RecordingRouteTransport.DialAttempt(host: "192.168.1.44", port: 54321)
        ])
    }

    @Test("A refusal at the first address stays the answer when the second address is silent")
    func firstRefusalStaysTheAnswer() async {
        let transport = RecordingRouteTransport(failHosts: [
            "192.168.1.99": .unverifiedHandshakeRejection(.manualVerificationDenied),
            "192.168.1.44": .requestTimedOut
        ])

        await #expect(throws: ClientPairingError.refused(.notAccepted)) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(Self.payload(endpoints: ["lan://studio.local:54321"])),
                context: Self.tailnetPairingContext(
                    transport: transport,
                    hostAddressResolver: { _ in ["192.168.1.99", "192.168.1.44"] }
                )
            )
        }
    }

    @Test("After the digits, a failed address brings no second question to the owner", arguments: [
        NetworkAdapterError.unverifiedHandshakeRejection(.manualVerificationDenied),
        .requestTimedOut
    ])
    func failureAfterTheDigitsTriesNoOtherAddress(error: NetworkAdapterError) async throws {
        let transport = FakePairingTransport(pairError: error)
        let details = try QRScannerAdapter.parseManualInput(ManualPairingInput(
            hostAddress: "studio.local",
            portString: "54321",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString,
            hostName: "Studio Mac"
        ))

        await #expect(throws: ClientPairingError.self) {
            _ = try await QRScannerAdapter().pairHost(
                request: .manual(details),
                context: Self.tailnetPairingContext(
                    transport: transport,
                    hostAddressResolver: { _ in ["192.168.1.99", "192.168.1.44"] }
                )
            )
        }

        #expect(await transport.pairCalls.map(\.host) == ["192.168.1.99"])
    }
}
