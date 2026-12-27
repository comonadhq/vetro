import CoreProtocol

enum ButtonHolder: CaseIterable, Sendable {
    case trackpad
    case picture
    case pictureTool
    case mouse
    case gamepad
}

extension WorkspaceStore {
    var isLeftButtonFree: Bool {
        !buttonsTaken(from: .picture).contains(.left)
    }

    func buttonsTaken(from holder: ButtonHolder) -> Set<MouseButton> {
        ButtonHolder.allCases.filter { $0 != holder }.reduce(into: []) { $0.formUnion(buttonsHeld(by: $1)) }
    }

    func tellHoldersOfTakenButtons() {
        let isTaken = buttonsTaken(from: .trackpad).contains(.left)
        if trackpadEngine.isButtonTaken != isTaken {
            trackpadEngine.isButtonTaken = isTaken
        }
        let taken = buttonsTaken(from: .mouse)
        if physicalPointerTracker.takenButtons != taken {
            physicalPointerTracker.takenButtons = taken
        }
    }

    private func buttonsHeld(by holder: ButtonHolder) -> Set<MouseButton> {
        switch holder {
        case .trackpad: trackpadEngine.isDragging || trackpadEngine.buttonHold.isDown ? [.left] : []
        case .picture: pictureTouchEngine.isDragging ? [.left] : []
        case .pictureTool: productivity.deviceTouches.holdsTheButton ? [.left] : []
        case .mouse: physicalPointerTracker.heldButtons
        case .gamepad: productivity.deviceTouches.gamepad.heldButtons
        }
    }
}
