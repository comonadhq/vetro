import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing
import TransportCore

@Suite("Live tailnet Sign Out on a loopback test control", .serialized, .timeLimit(.minutes(3)))
struct LiveTailnetSignOutTests {
    @Test("A Sign Out leaves no state file, and the node then reopens waiting on a sign-in with no self node")
    func signOutThenReopenNeedsASignIn() async throws {
        try await withTestControl(requiringSignIn: true) { control, stateRoot in
            let configuration = try nodeConfiguration(TailnetPair.clientName, stateRoot: stateRoot)
            let driver = LiveTailnetNodeDriver(controlURL: control.url)
            let tailnet = ClientTailnet(driver: driver, configuration: configuration)
            try await tailnet.apply(tier: .personal, presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
            let waiting = try await awaitStatus(of: driver) { $0.signInURL != nil }
            try await control.completeSignIn(#require(waiting.signInURL))
            _ = try await awaitRunning(driver)

            try await tailnet.signOut()
            let stateFiles = try FileManager.default.contentsOfDirectory(
                atPath: configuration.stateDirectory.path(percentEncoded: false)
            )
            try await driver.start(configuration)
            let reopened = try await awaitStatus(of: driver) { status in
                status.backendState == .needsLogin || status.backendState == .running
            }
            await driver.stop()

            #expect(stateFiles == [])
            #expect(reopened.backendState == .needsLogin)
            #expect(reopened.selfNode == nil)
        }
    }
}
