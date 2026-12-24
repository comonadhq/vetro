import SwiftUI

struct VetroAction: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let systemImage: String
    var isOn = false
    var isEnabled = true
    let run: @MainActor () async -> Void

    func matches(_ word: String) -> Bool {
        let name = String(localized: title)
        return word.split(separator: " ").allSatisfy(name.localizedStandardContains)
    }
}

struct VetroSwitch: Identifiable {
    let action: VetroAction
    let sentence: LocalizedStringResource

    var id: String {
        action.id
    }
}

extension WorkspaceStore {
    var macSwitches: [VetroSwitch] {
        [
            VetroSwitch(
                action: VetroAction(
                    id: "macAudio",
                    title: "Mac Sound",
                    systemImage: "speaker.wave.2.fill",
                    isOn: isAudioEnabled
                ) { await self.setAudioEnabled(!self.isAudioEnabled) },
                sentence: "Plays the sound of the Mac on this device."
            ),
            VetroSwitch(
                action: VetroAction(
                    id: "clipboardSync",
                    title: "Clipboard Sync",
                    systemImage: "arrow.triangle.2.circlepath",
                    isOn: isClipboardSyncEnabled
                ) { await self.setClipboardSyncEnabled(!self.isClipboardSyncEnabled) },
                sentence: "Text that you copy on the Mac is also ready here."
            ),
            VetroSwitch(
                action: VetroAction(
                    id: "shortcutBar",
                    title: "Shortcut Bar",
                    systemImage: "command",
                    isOn: isShortcutBarVisible
                ) { self.toggleShortcutBar() },
                sentence: "Shows keys for the Mac app in front."
            )
        ]
    }

    var sendClipboardAction: VetroAction {
        VetroAction(
            id: "sendClipboard",
            title: "Send Clipboard",
            systemImage: "doc.on.clipboard",
            isEnabled: isEffectiveInputEnabled
        ) { await self.pushClipboardToHost() }
    }

    var macToolActions: [VetroAction] {
        [resourcesAction] + careActions + powerActions
    }

    private var resourcesAction: VetroAction {
        VetroAction(
            id: "resources",
            title: "Mac Resources",
            systemImage: "gauge.with.dots.needle.33percent"
        ) { await self.openResourceSheet() }
    }

    private var careActions: [VetroAction] {
        var actions: [VetroAction] = []
        if canControlHostCare {
            actions.append(VetroAction(id: "clearCaches", title: "Clear Caches", systemImage: "trash") {
                _ = await self.openCleanupSheet()
            })
            actions.append(VetroAction(id: "removeApp", title: "Remove App", systemImage: "app.badge.checkmark") {
                _ = await self.openRemoveAppSheet()
            })
        }
        if supportsHostRemoteUpdate {
            actions.append(VetroAction(id: "macUpdate", title: "Mac App Update", systemImage: "arrow.down.circle") {
                await self.openHostUpdateSheet()
            })
        }
        return actions
    }

    private var powerActions: [VetroAction] {
        guard canControlHostPower else {
            return []
        }
        return [
            VetroAction(id: "lockMac", title: "Lock Mac", systemImage: "lock") { _ = await self.requestLockMac() },
            VetroAction(id: "sleepMac", title: "Sleep Mac", systemImage: "moon.zzz") {
                self.presentSleepConfirmation()
            }
        ]
    }
}
