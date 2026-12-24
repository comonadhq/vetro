import Foundation
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Tailscale settings during a Session", .serialized)
struct TailscaleSessionSettingsTests {
    @Test("Remote Access asks before it ends a Session over Tailscale [control:remote-access-asks]")
    func remoteAccessAsksDuringATailscaleSession() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        #expect(await store.changeRemoteAccess(to: false) == .done)
        #expect(!store.isRemoteAccessOn)
        #expect(await store.changeRemoteAccess(to: true) == .done)

        store.activeTransportRoute = try .tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
        #expect(await store.changeRemoteAccess(to: false) == .asksFirst(macName: "Studio Mac"))
        #expect(store.isRemoteAccessOn)

        await store.disconnect(reason: "test complete")
        #expect(await store.changeRemoteAccess(to: false) == .done)
    }

    @Test("The device name stays during a Session over Tailscale [control:device-name-waits]")
    func deviceNameStaysDuringATailscaleSession() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let name = store.clientDeviceName
        store.activeTransportRoute = try .tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
        await store.renameTailnetDevice(to: "Kitchen Phone")
        #expect(store.clientDeviceName == name)

        await store.disconnect(reason: "test complete")
        await store.renameTailnetDevice(to: "Kitchen Phone")
        #expect(store.clientDeviceName == "Kitchen Phone")
    }
}
