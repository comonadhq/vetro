import CoreProtocol
import Foundation

struct DisplayShortcut: Identifiable, Equatable {
    let id: UInt32
    let title: String
    let isSelected: Bool
    let isVirtual: Bool
}

extension WorkspaceStore {
    var displayShortcuts: [DisplayShortcut] {
        guard case let .connected(_, displays, _) = connectionState, displays.count > 1,
              !faceIDLockController.shouldBlockVideoFrames else { return [] }
        let names = displays.map { shownName(of: $0) }
        let counts = Dictionary(grouping: names, by: { $0 }).mapValues(\.count)
        return zip(displays, names).enumerated().map { index, pair in
            let (display, name) = pair
            let title = counts[name] == 1 ? name : "\(name) · \(index + 1)"
            return DisplayShortcut(
                id: display.id,
                title: title,
                isSelected: activeDisplayID == display.id && focusedWindowInfo == nil,
                isVirtual: deviceDisplay.vetroDisplayID == display.id
            )
        }
    }

    func listedName(of display: DisplayDescriptor) -> String {
        displayShortcuts.first { $0.id == display.id }?.title ?? shownName(of: display)
    }

    func line(of display: DisplayDescriptor) -> String {
        if activeDisplayID == display.id, focusedWindowInfo == nil {
            return String(localized: "Shown now")
        }
        return display.id == deviceDisplay.vetroDisplayID
            ? String(localized: "In the shape of this \(ThisDevice.name)") : "\(display.width) x \(display.height)"
    }

    var canSwitchDisplay: Bool {
        isSceneActive && !isPalmOnControls && !faceIDLockController.shouldBlockVideoFrames
            && displayFocusState.pendingRequestID == nil && windows.arranging == nil
    }

    func chooseDisplay(_ id: UInt32, session: UUID) async {
        guard session == activeSessionToken, canSwitchDisplay,
              let choice = displayShortcuts.first(where: { $0.id == id }), !choice.isSelected else { return }
        finishPhoneText()
        await selectDisplay(id)
    }
}
