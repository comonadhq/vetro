import CryptoKit
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet State Key after a Sign Out or a State Reset")
struct TailnetStateKeyRenewalTests {
    enum Erasure: Sendable, CaseIterable {
        case hostSignOut
        case hostReset
        case clientSignOut
        case clientReset
    }

    private static let slowPolling = TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))

    @Test(
        "The next sign-in after a Sign Out or a reset uses a new state key [control:state-key-renewed]",
        arguments: Erasure.allCases
    )
    func nextSignInUsesANewStateKey(erasure: Erasure) async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = FakeTailnetNodeDriver()
        let nextKey = SymmetricKey(size: .bits256)

        try await erase(erasure, driver: driver, stateDirectory: stateDirectory) { nextKey }

        #expect(await driver.lastStartedStateKey == nextKey)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A state key that stays reports saved state, and the state files still go [control:state-key-stays]")
    func stateKeyThatStaysReportsSavedState() async throws {
        let stateDirectory = try makeStateDirectory()
        let tailnet = HostTailnet(
            driver: FakeTailnetNodeDriver(),
            configuration: configuration(stateDirectory),
            polling: Self.slowPolling
        ) {
            throw NetworkAdapterError.peerPersistenceFailed("the Keychain is locked")
        }

        await #expect(throws: TailnetSignOutError.stateFilesRemain(.stateUnreadable)) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }

        let leftFiles = try FileManager.default.contentsOfDirectory(
            atPath: stateDirectory.path(percentEncoded: false)
        )
        #expect(leftFiles.isEmpty)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    private func erase(
        _ erasure: Erasure,
        driver: FakeTailnetNodeDriver,
        stateDirectory: URL,
        renewStateKey: @escaping TailnetStateKeyRenewal
    ) async throws {
        let configuration = configuration(stateDirectory)
        switch erasure {
        case .hostSignOut, .hostReset:
            let tailnet = HostTailnet(
                driver: driver,
                configuration: configuration,
                polling: Self.slowPolling,
                renewStateKey: renewStateKey
            )
            if erasure == .hostSignOut {
                try await tailnet.signOut(pairings: InMemoryPeerStore())
            } else {
                try await tailnet.resetState()
            }
            try await tailnet.signIn()
        case .clientSignOut, .clientReset:
            let tailnet = ClientTailnet(
                driver: driver,
                configuration: configuration,
                polling: Self.slowPolling,
                renewStateKey: renewStateKey
            )
            try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: false)
            if erasure == .clientSignOut {
                try await tailnet.signOut()
            } else {
                try await tailnet.resetState()
            }
            try await tailnet.signIn(nodeName: configuration.nodeName)
        }
    }

    private func configuration(_ stateDirectory: URL) -> TailnetNodeConfiguration {
        TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "Studio Mac"),
            stateDirectory: stateDirectory,
            stateKey: SymmetricKey(size: .bits256)
        )
    }
}
