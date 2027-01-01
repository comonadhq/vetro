import Carbon.HIToolbox
import CoreProtocol
import Foundation
import InputEngine
import Testing
@testable import VetroHost

@MainActor
@Suite("The lock shortcut on the layout of the Mac")
struct HostLockShortcutTests {
    @Test("The lock shortcut presses the key for Q on a French Mac [control:host-lock-shortcut-layout]")
    func lockShortcutPressesTheKeyForQ() throws {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.French"] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        let source = try #require(sources?.first)
        let property = try #require(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        let french = MacKeyLayout(layoutData: data, keyboardType: 40)

        let chord: KeyModifiers = [.control, .command]
        #expect(SystemHostPowerControlPort.lockScreenKey(on: french) == MacKeyPress(scancode: 0x00, modifiers: chord))
        #expect(SystemHostPowerControlPort.lockScreenKey(on: MacKeyLayout())
            == MacKeyPress(scancode: 0x0C, modifiers: chord))
    }
}
