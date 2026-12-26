import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("The scripted transport of the tests")
struct ScriptedTransportTests {
    @Test("A cut connection also ends a receive that starts later")
    func aDropEndsALaterReceive() async {
        let transport = ScriptedDisplayFocusTransport()
        await transport.simulateDrop()
        await #expect(throws: NetworkAdapterError.connectionClosed) { try await transport.receiveFrame() }
    }

    @Test("A closed connection also ends a receive that starts later")
    func aCloseEndsALaterReceive() async {
        let transport = ScriptedDisplayFocusTransport()
        await transport.close()
        await #expect(throws: NetworkAdapterError.connectionClosed) { try await transport.receiveFrame() }
    }
}
