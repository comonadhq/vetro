import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing
import TransportCore

@Suite("Live tailnet Sign Out on a loopback test control", .serialized, .timeLimit(.minutes(3)))
struct LiveTailnetSignOutTests {
    @Test(
        "After a Sign Out, no state file stays, a new sign-in is necessary, and a backup does not open [control:state-backup-stays-closed]"
    )
    func signOutThenReopenNeedsASignIn() async throws {
        try await withTestControl(requiringSignIn: true) { control, stateRoot in
            let configuration = try nodeConfiguration(TailnetPair.clientName, stateRoot: stateRoot)
            let driver = LiveTailnetNodeDriver(controlURL: control.url)
            let tailnet = ClientTailnet(
                driver: driver,
                configuration: configuration,
                renewStateKey: freshStateKey
            )
            try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
            let waiting = try await awaitStatus(of: driver) { $0.signInURL != nil }
            try await control.completeSignIn(#require(waiting.signInURL))
            _ = try await awaitRunning(driver)

            let backup = stateRoot.appending(path: "backup")
            try FileManager.default.copyItem(at: configuration.stateDirectory, to: backup)

            try await tailnet.signOut()
            let stateFiles = try FileManager.default.contentsOfDirectory(
                atPath: configuration.stateDirectory.path(percentEncoded: false)
            )
            try await driver.start(configuration)
            let reopened = try await awaitStatus(of: driver) { status in
                status.backendState == .needsLogin || status.backendState == .running
            }
            await driver.stop()
            try FileManager.default.removeItem(at: configuration.stateDirectory)
            try FileManager.default.copyItem(at: backup, to: configuration.stateDirectory)

            await #expect(throws: TailnetDriverError.stateUnreadable) {
                try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
            }
            #expect(stateFiles == [])
            #expect(reopened.backendState == .needsLogin)
            #expect(reopened.selfNode == nil)
        }
    }
}
