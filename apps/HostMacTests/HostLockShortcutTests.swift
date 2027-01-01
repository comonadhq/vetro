import CoreProtocol
import InputEngine
import Testing
@testable import VetroHost

@MainActor
@Suite("The lock shortcut on the layout of the Mac")
struct HostLockShortcutTests {
    @Test("The lock shortcut presses the key for Q on a French Mac [control:host-lock-shortcut-layout]")
    func lockShortcutPressesTheKeyForQ() throws {
        let french = try systemKeyLayout("French")

        let chord: KeyModifiers = [.control, .command]
        #expect(SystemHostPowerControlPort.lockScreenKey(on: french) == MacKeyPress(scancode: 0x00, modifiers: chord))
        #expect(SystemHostPowerControlPort.lockScreenKey(on: MacKeyLayout())
            == MacKeyPress(scancode: 0x0C, modifiers: chord))
    }
}
