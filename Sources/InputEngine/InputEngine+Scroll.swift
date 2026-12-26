import CoreProtocol

public struct ScrollPlaces: Sendable {
    let isMap: @Sendable (GlobalPointerPoint) async -> Bool
    let waitLimit: @Sendable () async -> Void

    public init(
        isMap: @escaping @Sendable (GlobalPointerPoint) async -> Bool,
        waitLimit: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(50)) }
    ) {
        self.isMap = isMap
        self.waitLimit = waitLimit
    }
}

extension InputEngine {
    func post(_ scroll: ScrollInjection) throws(InputEngineError) {
        try postSteps(scrollGate.take(scroll, asks: scrollPlaces != nil))
        if scroll.phase == .active(.began), scrollGate.isUndecided {
            askForScrollPlace(at: scroll.location ?? tracker.lastPointer)
        }
    }

    func postSteps(_ steps: [ScrollInjection]) throws(InputEngineError) {
        for step in steps {
            try postAction(.scroll(step))
        }
    }

    func throughTheScrollGate(_ action: InjectedHIDAction) -> [InjectedHIDAction] {
        guard case let .scroll(scroll) = action else {
            return [action]
        }
        return scrollGate.take(scroll, asks: false).map(InjectedHIDAction.scroll)
    }

    private func askForScrollPlace(at point: GlobalPointerPoint) {
        guard let scrollPlaces else {
            return
        }
        let question = scrollGate.number
        scrollQuestion?.cancel()
        scrollQuestion = Task { [weak self] in
            let isMap = await scrollPlaces.isMap(point)
            await self?.decideScroll(question, isMap: isMap)
        }
        Task { [weak self] in
            await scrollPlaces.waitLimit()
            await self?.decideScroll(question, isMap: false)
        }
    }

    private func decideScroll(_ question: Int, isMap: Bool) {
        guard !Task.isCancelled else {
            return
        }
        let steps = scrollGate.decide(question, isMap: isMap)
        if !steps.isEmpty, canInjectNow {
            try? postSteps(steps)
        }
    }

    private var canInjectNow: Bool {
        isSessionInputEnabled && permissionChecker.isAccessibilityTrusted()
            && !sessionSecurityChecker.isScreenLocked() && !sessionSecurityChecker.isSecureEventInputEnabled()
    }
}
