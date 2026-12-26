import SwiftUI

struct VetroAction: Identifiable {
    let function: VetroFunction
    var isOn = false
    let run: @MainActor () async -> Void

    var id: String {
        function.id
    }

    init(_ function: VetroFunction, isOn: Bool = false, run: @escaping @MainActor () async -> Void) {
        self.function = function
        self.isOn = isOn
        self.run = run
    }

    func isReady(_ facts: FunctionFacts) -> Bool {
        isOn || function.block(facts) == nil
    }
}

extension WorkspaceStore {
    var macSwitches: [VetroAction] {
        [
            VetroAction(.macSound, isOn: isAudioEnabled) { await self.setAudioEnabled(!self.isAudioEnabled) },
            VetroAction(.clipboardSync, isOn: isClipboardSyncEnabled) {
                await self.setClipboardSyncEnabled(!self.isClipboardSyncEnabled)
            },
            VetroAction(.shortcutBar, isOn: isShortcutBarVisible) { self.toggleShortcutBar() }
        ]
    }

    var macModes: [VetroAction] {
        [
            VetroAction(.gamepad, isOn: screenSetup.hasGamepad) {
                self.setGamepad(isOn: !self.screenSetup.hasGamepad)
            }
        ] + (macUnlockAuthenticator.isSupportedDevice ? [] : [pencilMode])
            + (showsSimulatorFingers ? [simulatorMode] : [])
    }

    private var pencilMode: VetroAction {
        VetroAction(.pencil, isOn: wantsPencil) { self.setPencil(isOn: !self.wantsPencil) }
    }

    private var simulatorMode: VetroAction {
        VetroAction(.simulatorFingers, isOn: wantsSimulatorFingers) {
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
