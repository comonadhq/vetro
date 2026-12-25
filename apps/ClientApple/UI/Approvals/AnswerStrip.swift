import CoreProtocol
import SwiftUI

enum AnswerStrip {
    case approval(ApprovalCard, waiting: ClientAsk?)
    case job(JobBoard, waiting: ClientAsk?)
    case ask(ClientAsk)

    var ask: ClientAsk? {
        switch self {
        case let .approval(_, waiting), let .job(_, waiting): waiting
        case let .ask(ask): ask
        }
    }
}

extension WorkspaceStore {
    var answerStrip: AnswerStrip? {
        let ask = visibleAsk.flatMap { isAskPanelOpen || $0.state == .proposed ? nil : $0 }
        if let card = approvalCard {
            let isOwnStep = card.request.subject.isAskStep && ask?.isRunning != true
            return .approval(card, waiting: isOwnStep || ask?.fingerStep != nil ? nil : ask)
        }
        if let news = jobStripNews, ask?.fingerStep == nil {
            return .job(news, waiting: ask)
        }
        return ask.map(AnswerStrip.ask)
    }

    func isAnswerStripLow(on picture: CGSize, above freeHeight: CGFloat) -> Bool {
        guard let step = answerStrip?.ask?.fingerStep else {
            return false
        }
        let frame = cursorState.containerRect(
            of: step.target.frame.unitRect, in: picture, videoSize: videoRenderer.videoSize
        )
        return frame.midY < freeHeight / 2
    }
}

struct AnswerStripView: View {
    let store: WorkspaceStore
    let strip: AnswerStrip

    var body: some View {
        VStack(spacing: 0) {
            switch strip {
            case let .approval(card, _): ApprovalStripView(store: store, card: card)
            case let .job(board, _): JobStripView(store: store, board: board)
            case .ask: EmptyView()
            }
            if let ask = strip.ask {
                AskStripView(store: store, ask: ask)
            }
        }
    }
}
