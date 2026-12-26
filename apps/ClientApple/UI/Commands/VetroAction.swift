import SwiftUI

struct VetroAction: Identifiable {
    let function: VetroFunction
    var isOn = false
    var closesPanel = false
    let run: @MainActor () async -> Void

    var id: String {
        function.id
    }

    init(
        _ function: VetroFunction,
        isOn: Bool = false,
        closesPanel: Bool = false,
        run: @escaping @MainActor () async -> Void
    ) {
        self.function = function
        self.isOn = isOn
        self.closesPanel = closesPanel
        self.run = run
    }
}

extension WorkspaceStore {
    var macSwitches: [VetroAction] {
        [
            VetroAction(.macSound, isOn: isAudioEnabled) { await self.setAudioEnabled(!self.isAudioEnabled) },
            VetroAction(.clipboardSync, isOn: isClipboardSyncEnabled) {
                await self.setClipboardSyncEnabled(!self.isClipboardSyncEnabled)
            },
            VetroAction(.shortcutBar, isOn: isShortcutBarVisible) { self.toggleShortcutBar() },
            VetroAction(.gamepad, isOn: screenSetup.hasGamepad, closesPanel: true) {
                self.setGamepad(isOn: !self.screenSetup.hasGamepad)
            }
        ] + (macUnlockAuthenticator.isSupportedDevice ? [] : [pencilSwitch])
            + (showsSimulatorSwitch ? [simulatorSwitch] : [])
    }

    private var pencilSwitch: VetroAction {
        VetroAction(.pencil, isOn: wantsPencil, closesPanel: true) { self.setPencil(isOn: !self.wantsPencil) }
    }

    private var simulatorSwitch: VetroAction {
        VetroAction(.simulatorFingers, isOn: wantsSimulatorFingers, closesPanel: true) {
            self.setSimulatorFingers(isOn: !self.wantsSimulatorFingers)
        }
    }

    var sendClipboardAction: VetroAction {
        VetroAction(.sendClipboard) { await self.pushClipboardToHost() }
    }

    var macToolActions: [VetroAction] {
        [
            VetroAction(.trackingSpeed) { self.openSpeedCard() },
            VetroAction(.macResources) { await self.openResourceSheet() },
            VetroAction(.freeUpSpace) { await self.openFreeUpSpace() },
            VetroAction(.removeApp) { _ = await self.openRemoveAppSheet() },
            VetroAction(.macAppUpdate) { await self.openHostUpdateSheet() },
            VetroAction(.lockMac) { _ = await self.requestLockMac() },
            VetroAction(.sleepMac) { self.presentSleepConfirmation() }
        ]
    }
}
