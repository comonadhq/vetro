import CoreProtocol
import Foundation

enum GuideCard: Equatable, Sendable {
    case practice(FirstPractice.Card)
    case hint(HintTopic)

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

    static func load(from defaults: UserDefaults?) -> Set<HintTopic> {
        Set((defaults?.stringArray(forKey: storageKey) ?? []).compactMap(HintTopic.init(storedName:)))
    }

    static func save(_ topics: Set<HintTopic>, to defaults: UserDefaults?) {
        defaults?.set(topics.map(\.storedName).sorted(), forKey: storageKey)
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
        let hint = touchAndToolbar.waitingHint.flatMap { !$0.opensSheet && isActive($0) ? GuideCard.hint($0) : nil }
        guard !screenSetup.hasGamepad else {
            return hint == .hint(.mode(.gamepad)) ? hint : nil
        }
        return touchAndToolbar.practice.map { practice in
            .practice(touchAndToolbar.hasEndedPractice ? .finished : practice.card(for: screenSetup.model))
        } ?? hint
    }

    private func isActive(_ topic: HintTopic) -> Bool {
        switch topic {
        case let .tool(tool): screenSetup.isActive(tool)
        case let .mode(mode): works(mode)
        }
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

    private var canPractice: Bool {
        inputBlockReason == nil && isEffectiveInputEnabled && !screenSetup.hasGamepad
    }

    func notePractice(_ event: InputEvent) {
        guard touchAndToolbar.practice != nil, !touchAndToolbar.hasEndedPractice else {
            return
        }
        guard canPractice, isWorkspaceFocused else {
            guide.reader = PracticeReader()
            return
        }
        if let step = guide.reader.read(event) {
            finishPractice(step)
        }
    }

    func notePictureZoom() {
        if canPractice, cursorState.zoomScale > PracticeReader.biggerScale {
            finishPractice(.bigger)
        }
    }

    var practicesThePicture: Bool {
        if case .practice(.step(.bigger, _, _)) = visibleGuideCard { true } else { false }
    }

    func practiceAgain() {
        touchAndToolbar.hasEndedPractice = false
        guideDefaults?.set(false, forKey: TouchGestureGuidePreference.dismissedStorageKey)
        touchAndToolbar.practice = nil
        touchAndToolbar.waitingHint = nil
        if connectionState.isConnected {
            openPage = nil
            endGamepad()
            startPracticeIfNeeded()
        }
    }

    private func finishPractice(_ step: PracticeStep) {
        guard let practice = touchAndToolbar.practice, !touchAndToolbar.hasEndedPractice,
              !practice.done.contains(step)
        else {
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
        if case let .hint(topic) = card {
            hintDidShow(topic)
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
        case let .hint(topic):
            endHint(topic)
        }
    }

    func endHint(_ topic: HintTopic) {
        if touchAndToolbar.waitingHint == topic {
            touchAndToolbar.waitingHint = nil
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

    func noteUse(of topic: HintTopic) {
        if let waiting = touchAndToolbar.waitingHint, !waiting.opensSheet, !isActive(waiting) {
            touchAndToolbar.waitingHint = nil
        }
        guard touchAndToolbar.hasEndedPractice,
              topic != .tool(.commands),
              topic.opensSheet || isActive(topic),
              !touchAndToolbar.shownHints.contains(topic)
        else {
            return
        }
        touchAndToolbar.waitingHint = topic
    }

    func sheetHint(for tool: ScreenTool) -> LocalizedStringResource? {
        touchAndToolbar.practice == nil && touchAndToolbar.waitingHint == .tool(tool) ? tool.hint : nil
    }

    func hintDidShow(_ topic: HintTopic) {
        markHintsShown([topic])
    }

    private func savePracticeEnd() {
        touchAndToolbar.hasEndedPractice = true
        guideDefaults?.set(true, forKey: TouchGestureGuidePreference.dismissedStorageKey)
        markHintsShown(ScreenTool.allCases.filter(screenSetup.isActive).map(HintTopic.tool))
    }

    private func markHintsShown(_ topics: [HintTopic]) {
        touchAndToolbar.shownHints.formUnion(topics)
        ToolHintPreference.save(touchAndToolbar.shownHints, to: guideDefaults)
    }
}

private extension HintTopic {
    var opensSheet: Bool {
        switch self {
        case .tool(.commands), .tool(.windows), .tool(.mac): true
        case .tool(.pointer), .tool(.touch), .tool(.split), .tool(.keyboard), .mode: false
        }
    }
}
