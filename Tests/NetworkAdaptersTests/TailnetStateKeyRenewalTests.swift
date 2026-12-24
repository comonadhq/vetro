import CryptoKit
import Foundation
import Synchronization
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

    @Test("A state key that stays reports saved state, and a second Sign Out repairs it [control:state-key-stays]")
    func secondSignOutRepairsAStateKeyThatStays() async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = FakeTailnetNodeDriver()
        let isKeychainLocked = Mutex(true)
        let nextKey = SymmetricKey(size: .bits256)
        let tailnet = HostTailnet(
            driver: driver,
            configuration: configuration(stateDirectory),
            polling: Self.slowPolling
        ) {
            guard !isKeychainLocked.withLock({ $0 }) else {
                throw NetworkAdapterError.peerPersistenceFailed("the Keychain is locked")
            }
            return nextKey
        }

        await #expect(throws: TailnetSignOutError.stateFilesRemain(.stateUnreadable)) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }

        let leftFiles = try FileManager.default.contentsOfDirectory(
            atPath: stateDirectory.path(percentEncoded: false)
        )
        #expect(leftFiles.isEmpty)

        isKeychainLocked.withLock { $0 = false }
        try await tailnet.signOut(pairings: InMemoryPeerStore())
        try await tailnet.signIn()

        #expect(await driver.calls.count { $0 == .logout } == 1)
        #expect(await driver.lastStartedStateKey == nextKey)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A Stop Hosting while the node closes does not stop the erase of a Sign Out [control:state-erase-completes]")
    func stopHostingDuringASignOutKeepsTheErase() async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = FakeTailnetNodeDriver()
        let nextKey = SymmetricKey(size: .bits256)
        let tailnet = HostTailnet(
            driver: driver,
            configuration: configuration(stateDirectory),
            polling: Self.slowPolling
        ) { nextKey }
        await driver.holdNext(.stop)
        let signingOut = Task { try await tailnet.signOut(pairings: InMemoryPeerStore()) }
        await driver.untilHeld(.stop)

        await tailnet.stopServing()
        await driver.releaseHeld(.stop)
        try await signingOut.value
        try await tailnet.signIn()

        #expect(await driver.lastStartedStateKey == nextKey)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A sign-in while a Sign Out closes the node waits and uses the new key [control:state-sign-in-waits]")
    func signInDuringASignOutUsesTheNewKey() async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = FakeTailnetNodeDriver()
        let nextKey = SymmetricKey(size: .bits256)
        let tailnet = HostTailnet(
            driver: driver,
            configuration: configuration(stateDirectory),
            polling: Self.slowPolling
        ) { nextKey }
        await driver.holdNext(.stop)
        let signingOut = Task { try await tailnet.signOut(pairings: InMemoryPeerStore()) }
        await driver.untilHeld(.stop)

        let signingIn = Task { try await tailnet.signIn() }
        try await Task.sleep(for: .milliseconds(50))
        await driver.releaseHeld(.stop)
        try await signingOut.value
        try await signingIn.value

        #expect(await driver.lastStartedStateKey == nextKey)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A start that cuts a reset short makes the reset fail [control:state-erase-cut-short]")
    func startThatCutsAResetShortMakesItFail() async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = FakeTailnetNodeDriver()
        let runtime = TailnetNodeRuntime(
            driver: driver,
            configuration: configuration(stateDirectory),
            polling: Self.slowPolling
        )
        await driver.holdNext(.stop)
        let resetting = Task { try await runtime.reset() }
        await driver.untilHeld(.stop)

        try await runtime.start()
        await driver.releaseHeld(.stop)

        await #expect(throws: TailnetDriverError.stateUnreadable) {
            try await resetting.value
        }
        await runtime.stop()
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
