import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
@Suite("An iPhone stops lending when it may not go on")
struct LentMicrophoneLimitTests {
    @Test("A tap that reaches the background starts no Tailscale node [control:lend-tailscale-away]")
    func lateTapStartsNoNode() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let phone = try await SessionPhone.start(
            doubles: SessionPhoneDoubles(clientTailnet: makeTestClientTailnet(driver: driver))
        )
        let store = phone.store
        _ = try store.identityStore.loadOrCreateStaticKey()
        store.isRemoteAccessOn = true
        store.tailnetSettings.setHasStoredSignIn(true)
        await store.enqueueTailnetPolicy(presence: .background).value
        let away = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: phone.studio.publicKeyHex,
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        guard case .refused(.noAnswer) = await store.openWordLine(to: away) else {
            Issue.record("A phone in the background opened a line")
            return
        }
        #expect(await !driver.calls.contains(.start))
        #expect(store.tailnetCommand == .stop)
        await phone.stop()
    }
}
