import CoreProtocol

public extension AskFinder {
    static func canRunUnasked(
        _ action: AskAction, on control: ScreenControl, in reading: ScreenReading, isKnown: Bool = false
    ) -> Bool {
        guard reading.isComplete, !reading.isQuestion, reading.controls.contains(control),
              !control.isInWebPage, !control.isMadeByPage, !KnownSteps.isGuarded(control.name),
              !needsFinger(control, in: reading) else { return false }
        return switch (action, control.kind) {
        case let (.type(text), .field): !text.isEmpty
        case (.turnOn, .onOffSwitch), (.turnOff, .onOffSwitch): true
        case (.press, .menu): !KnownSteps.endsWork(control.name)
        case (.press, .tab):
            !KnownSteps.endsWork(control.name)
                && (!control.isRadio || isKnown || KnownSteps.isHarmless(control.name))
        case (.press, .button): !KnownSteps.endsWork(control.name)
        default: false
        }
    }

    static func canRunUnasked(_ command: MenuCommandName) -> Bool {
        guard let name = command.path.last, !requiresManualMenu(command) else { return false }
        return KnownSteps.isHarmless(name) && !KnownSteps.endsWork(name)
    }
}
