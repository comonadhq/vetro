import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Tailnet Recovery Actions")
@MainActor
struct HostTailnetRecoveryTests {
    @Test("Sign In Again clears the stored sign-in, empties the node state directory, then asks for a new sign-in")
    func signInAgainResetsTheNodeThenSignsIn() async throws {
        let stateDirectory = FileManager.default.temporaryDirectory
            .appending(path: "vetro-host-reset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: false)
        try Data("VTS1 sealed with a lost key".utf8).write(to: stateDirectory.appending(path: "vetro-node.state"))
        let settings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let controller = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver, stateDirectory: stateDirectory),
            tailnetSettings: settings
        )
        controller.applyTailnetNodeState(.failed(.stateUnreadable))

        await controller.performRemoteSetupAction(.signInAgain)

        #expect(settings.hasStoredSignIn == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: stateDirectory.path(percentEncoded: false)).isEmpty)
        #expect(await driver.calls.contains(.beginInteractiveLogin))
        await controller.stopHosting()
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test(
        "A stopped node asks to start hosting only when a sign-in is stored and hosting is off",
        arguments: [
            (false, startHostingStep),
            (true, RemoteSetupStep(line: "Sign in to your tailnet", action: .signIn, showsProgress: false))
        ] as [(Bool, RemoteSetupStep)]
    )
    func storedSignInAsksToStartHostingOnlyWhileHostingIsOff(isHosting: Bool, expected: RemoteSetupStep) {
        let step = remoteSetupStep(for: .stopped, openedSignInURL: nil, hasStoredSignIn: true, isHosting: isHosting)

        #expect(step == expected)
    }

    @Test("After a relaunch with a stored sign-in, Start Hosting in Remote Setup starts hosting and the node")
    func storedSignInWithHostingOffOffersStartHosting() async throws {
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )
        let offered = controller.remoteSetupStep

        await controller.performRemoteSetupAction(.startHosting)

        #expect(offered == startHostingStep)
        #expect(controller.isHosting)
        #expect(await driver.calls.contains(.start))
        await controller.stopHosting()
    }
}

private let startHostingStep = RemoteSetupStep(
    line: "Starts when hosting starts",
    action: .startHosting,
    showsProgress: false
)
