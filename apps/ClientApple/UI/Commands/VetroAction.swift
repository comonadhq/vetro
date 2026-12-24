import SwiftUI

struct VetroAction: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let systemImage: String
    var isOn = false
    var isChecked = false
    var isEnabled = true
    var closesPanel = true
    let run: @MainActor () async -> Void

    func matches(_ word: String) -> Bool {
        let name = String(localized: title)
        return word.split(separator: " ").allSatisfy(name.localizedStandardContains)
    }
}

extension WorkspaceStore {
    var soundAndClipboardActions: [VetroAction] {
        let isPlaying = isAudioEnabled
        let isSyncing = isClipboardSyncEnabled
        return [
            VetroAction(
                id: "macAudio",
                title: isPlaying ? "Mute Mac Audio" : "Play Mac Audio",
                systemImage: isPlaying ? "speaker.wave.2.fill" : "speaker.slash",
                isOn: isPlaying,
                closesPanel: false
            ) { await self.setAudioEnabled(!isPlaying) },
            VetroAction(
                id: "sendClipboard",
                title: "Send Clipboard",
                systemImage: "doc.on.clipboard",
                isEnabled: isEffectiveInputEnabled
            ) { await self.pushClipboardToHost() },
            VetroAction(
                id: "clipboardSync",
                title: "Clipboard Sync",
                systemImage: "arrow.triangle.2.circlepath",
                isOn: isSyncing,
                isChecked: isSyncing,
                closesPanel: false
            ) { await self.setClipboardSyncEnabled(!isSyncing) }
        ]
    }

    var macToolActions: [VetroAction] {
        [shortcutBarAction, resourcesAction] + careActions + powerActions
    }

    private var shortcutBarAction: VetroAction {
        VetroAction(
            id: "shortcutBar",
            title: "Shortcut Bar",
            systemImage: "command",
            isOn: isShortcutBarVisible,
            isChecked: isShortcutBarVisible,
            closesPanel: false
        ) { self.toggleShortcutBar() }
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
