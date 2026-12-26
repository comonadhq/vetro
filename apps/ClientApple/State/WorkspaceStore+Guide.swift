import CoreProtocol
import Foundation

enum GuideCard: Equatable, Sendable {
    case practice(FirstPractice.Card)
    case hint(ScreenTool)

    var closesByItself: Bool {
        switch self {
        case .practice(.step): false
        case .practice(.finished), .hint: true
        }
    }
}

struct GuideRuntime {
    var reader = PracticeReader()
    var closing: Task<Void, Never>?
    var shownCard: GuideCard?
    var visibleTime: Duration = .seconds(6)
}

enum ToolHintPreference {
    static let storageKey = "uk.co.comonad.vetro.client.toolHintsShown"

    static func load(from defaults: UserDefaults?) -> Set<ScreenTool> {
        Set((defaults?.stringArray(forKey: storageKey) ?? []).compactMap(ScreenTool.init(rawValue:)))
    }

    static func save(_ tools: Set<ScreenTool>, to defaults: UserDefaults?) {
        defaults?.set(tools.map(\.rawValue).sorted(), forKey: storageKey)
    }
}

extension WorkspaceStore {
    private var guideDefaults: UserDefaults? {
        productivityConfig.gestureGuideDefaults
    }

    var visibleGuideCard: GuideCard? {
        guard connectionState.isConnected,
              isEffectiveInputEnabled,
              inputBlockReason == nil,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            return nil
        }
        if let practice = touchAndToolbar.practice {
            return .practice(touchAndToolbar.hasEndedPractice ? .finished : practice.card(for: screenSetup.model))
        }
        guard let tool = touchAndToolbar.waitingHint, !tool.opensSheet, screenSetup.isActive(tool) else {
            return nil
        }
        return .hint(tool)
    }

    var needsKeyboardForPractice: Bool {
        !screenSetup.isKeyboardShown && !screenState.hasHardwareKeyboard
    }

    func startPracticeIfNeeded() {
        touchAndToolbar.waitingHint = nil
        guard !touchAndToolbar.hasEndedPractice else {
            touchAndToolbar.practice = nil
            return
        }
        guide.reader = PracticeReader()
        touchAndToolbar.practice = touchAndToolbar.practice ?? FirstPractice()
    }

    func notePractice(_ event: InputEvent) {
        guard let practice = touchAndToolbar.practice, !touchAndToolbar.hasEndedPractice else {
            return
        }
        guard inputBlockReason == nil, isEffectiveInputEnabled, isWorkspaceFocused else {
            guide.reader = PracticeReader()
            return
        }
        guard let step = guide.reader.read(event), !practice.done.contains(step) else {
            return
        }
        touchAndToolbar.practice = practice.finishing(step)
        endPracticeIfFinished()
    }

    func endPracticeIfFinished() {
        guard touchAndToolbar.practice?.card(for: screenSetup.model) == .finished,
              !touchAndToolbar.hasEndedPractice
        else {
            return
        }
        savePracticeEnd()
    }

    func guideCardDidShow(_ card: GuideCard) -> Bool {
        guard guide.shownCard != card else {
            return false
        }
        guide.shownCard = card
        guide.closing?.cancel()
        if case let .hint(tool) = card {
            hintDidShow(tool)
        }
        if card.closesByItself {
            let visibleTime = guide.visibleTime
            guide.closing = Task {
                try? await Task.sleep(for: visibleTime)
                if !Task.isCancelled, visibleGuideCard == card {
                    closeGuideCard()
                }
            }
        }
        return true
    }

    func guideCardDidHide(_ card: GuideCard) {
        guide.shownCard = nil
        guide.closing?.cancel()
        switch card {
        case .practice(.step):
            break
        case .practice(.finished):
            touchAndToolbar.practice = nil
        case let .hint(tool) where touchAndToolbar.waitingHint == tool:
            touchAndToolbar.waitingHint = nil
        case .hint:
            break
        }
    }

    func endCoveredGuideCard() {
        if visibleGuideCard == nil, let card = guide.shownCard {
            guideCardDidHide(card)
        }
    }

    func closeGuideCard() {
        guard touchAndToolbar.practice == nil else {
            if !touchAndToolbar.hasEndedPractice {
                savePracticeEnd()
            }
            touchAndToolbar.practice = nil
            return
        }
        touchAndToolbar.waitingHint = nil
    }

    func noteToolUse(_ tool: ScreenTool) {
        if let waiting = touchAndToolbar.waitingHint, !waiting.opensSheet, !screenSetup.isActive(waiting) {
            touchAndToolbar.waitingHint = nil
        }
        guard touchAndToolbar.hasEndedPractice,
              tool != .commands,
              tool.opensSheet || screenSetup.isActive(tool),
              !touchAndToolbar.shownHints.contains(tool)
        else {
            return
        }
        touchAndToolbar.waitingHint = tool
    }

    func sheetHint(for tool: ScreenTool) -> LocalizedStringResource? {
        touchAndToolbar.practice == nil && touchAndToolbar.waitingHint == tool ? tool.hint : nil
    }

    func hintDidShow(_ tool: ScreenTool) {
        markHintsShown([tool])
    }

    private func savePracticeEnd() {
        touchAndToolbar.hasEndedPractice = true
        guideDefaults?.set(true, forKey: TouchGestureGuidePreference.dismissedStorageKey)
        markHintsShown(ScreenTool.allCases.filter(screenSetup.isActive))
    }

    private func markHintsShown(_ tools: [ScreenTool]) {
        touchAndToolbar.shownHints.formUnion(tools)
        ToolHintPreference.save(touchAndToolbar.shownHints, to: guideDefaults)
    }
}

private extension ScreenTool {
    var opensSheet: Bool {
        switch self {
        case .commands, .windows, .mac: true
        case .pointer, .touch, .split, .keyboard: false
        }
    }
}
