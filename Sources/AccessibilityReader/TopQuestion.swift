struct TopQuestion {
    let part: WindowPart
    let window: AccessibilityElement
}

extension AccessibilityPort {
    func topQuestion(
        over root: WindowPart,
        of processID: Int32,
        until deadline: ContinuousClock.Instant,
        while isStillRight: () -> Bool = { true }
    ) throws(AccessibilityFailure) -> TopQuestion? {
        let level = try parts(root.children, until: deadline, while: isStillRight)
        let windows = try windows(of: processID)
        return try question(over: root, level: level, windows: windows, until: deadline, while: isStillRight)
    }

    func question(
        over root: WindowPart,
        level: [WindowPart],
        windows: [AccessibilityElement],
        until deadline: ContinuousClock.Instant,
        while isStillRight: () -> Bool = { true }
    ) throws(AccessibilityFailure) -> TopQuestion? {
        let opened = try parts(windows, until: deadline, while: isStillRight)
        let modal = opened.first(where: \.isModal) ?? (root.isModal ? root : nil)
        let window = modal ?? root
        var top = modal
        var inside = window.element == root.element
            ? level : try parts(window.children, until: deadline, while: isStillRight)
        while let sheet = inside.first(where: { $0.role == WindowRules.sheet }) {
            top = sheet
            inside = try parts(sheet.children, until: deadline, while: isStillRight)
        }
        return top.map { TopQuestion(part: $0, window: window.element) }
    }

    func parts(
        _ elements: [AccessibilityElement],
        isQuestion: Bool = false,
        until deadline: ContinuousClock.Instant,
        while isStillRight: () -> Bool = { true }
    ) throws(AccessibilityFailure) -> [WindowPart] {
        var parts: [WindowPart] = []
        for element in elements {
            guard now < deadline, !Task.isCancelled, isStillRight() else {
                throw .noAnswer
            }
            do {
                try parts.append(isQuestion ? questionPart(element) : windowPart(element))
            } catch .gone {
                continue
            } catch {
                throw error
            }
        }
        return parts
    }

    func questionPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        var part = try windowPart(element)
        if part.role == WindowRules.staticText {
            part.text = try text(of: element)
        }
        return part
    }
}
