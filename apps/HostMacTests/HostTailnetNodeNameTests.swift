import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Tailnet Node Name and Lost Sign-In")
@MainActor
struct HostTailnetNodeNameTests {
    private struct StoredSignInRow {
        let hasStoredSignIn: Bool
        let read: TailnetNodeState
        let expected: TailnetNodeState
    }

    @Test("A sign-in that the node needs while the Host holds a stored sign-in carries the expired reason")
    func storedSignInGivesTheExpiredReason() throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let rows = [
            StoredSignInRow(
                hasStoredSignIn: true,
                read: .awaitingLogin(signInURL, reason: .notSignedIn),
                expected: .awaitingLogin(signInURL, reason: .keyExpired)
            ),
            StoredSignInRow(hasStoredSignIn: true, read: .signedOut(.notSignedIn), expected: .signedOut(.keyExpired)),
            StoredSignInRow(
                hasStoredSignIn: false,
                read: .awaitingLogin(signInURL, reason: .notSignedIn),
                expected: .awaitingLogin(signInURL, reason: .notSignedIn)
            )
        ]

        for row in rows {
            let controller = try makeRemoteSetupHost(
                hostTailnet: nil,
                tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: row.hasStoredSignIn)
            )
            controller.applyTailnetNodeState(row.read)
            #expect(controller.remoteSetup.nodeState == row.expected, "\(row.read), stored \(row.hasStoredSignIn)")
        }
    }

    @Test("A rename saves the name in the settings and restarts the serving node with it")
    func renameSavesTheNameAndRestartsTheNode() async throws {
        let settings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let controller = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: settings
        )
        try await controller.startHosting(port: 0)
        let renamed = try TailnetNodeName(validating: "office-vetro")

        await controller.renameTailnetNode(to: renamed)

        #expect(settings.nodeName == renamed)
        #expect(await driver.startedNodeNames == [.vetroNode(deviceName: "Studio Mac"), renamed])
        await controller.stopHosting()
    }

    @Test(
        "A saved Host name wins over the device name at the next launch [control:rename-saved-name-wins]",
        arguments: [("office-vetro", "office-vetro"), (nil, "studio-mac-vetro")] as [(String?, String)]
    )
    func savedNameWinsAtTheNextLaunch(saved: String?, started: String) async throws {
        let settings = try makeIsolatedHostTailnetSettings()
        if let saved {
            try settings.setNodeName(TailnetNodeName(validating: saved))
        }
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let supportDirectory = FileManager.default.temporaryDirectory
            .appending(path: "vetro-support-\(UUID().uuidString)")
        let tailnet = try #require(HostAppBootstrap.makeHostTailnet(
            stateKeyStore: HostTailnetStateKeyStore(backend: StubIdentityKeychainBackend()),
            settings: settings,
            driver: driver,
            deviceName: "Studio Mac",
            supportDirectory: supportDirectory
        ))

        try await tailnet.signIn()

        #expect(try await driver.startedNodeNames == [TailnetNodeName(validating: started)])
        try FileManager.default.removeItem(at: supportDirectory)
    }

    struct ReturnedNameRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let saved: String?
        let returned: String
        let line: String?
    }

    @Test(
        "A returned name unlike the saved name shows one admin console line [control:rename-returned-name-line]",
        arguments: [
            ReturnedNameRow(testDescription: "no saved name", saved: nil, returned: "studio-mac-vetro", line: nil),
            ReturnedNameRow(testDescription: "same name", saved: "office-vetro", returned: "office-vetro", line: nil),
            ReturnedNameRow(
                testDescription: "other name",
                saved: "office-vetro",
                returned: "office-vetro-1",
                line: "The admin console keeps the name office-vetro-1. "
                    + "Turn on \"Auto-generate from OS hostname\" there to use office-vetro."
            )
        ]
    )
    func returnedNameUnlikeTheSavedNameShowsTheAdminConsoleLine(row: ReturnedNameRow) throws {
        let settings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        if let saved = row.saved {
            try settings.setNodeName(TailnetNodeName(validating: saved))
        }
        let controller = makeRemoteSetupHost(hostTailnet: nil, tailnetSettings: settings)

        try controller.applyTailnetNodeState(.running(makeTailnetSelf(nodeName: row.returned)))

        #expect(controller.remoteSetupNodeNameLine == row.line)
    }
}
