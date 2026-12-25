#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum AskFixture: View {
        case looking
        case choose
        case text
        case step
        case stepByAI
        case finger
        case ended
        case twoStrips
        case textTooLong
        case lost

        var body: some View {
            AskFixtureScreen(fixture: self)
        }

        fileprivate var state: AskState? {
            switch self {
            case .looking, .twoStrips:
                .looking
            case .choose:
                .choose(
                    [Self.target("Next Page", x: 14000, y: 30000), Self.target("Next Page", x: 46000, y: 45000)]
                        .compactMap(\.self)
                )
            case .text, .textTooLong:
                Self.target("Search", kind: .field, x: 40000, y: 9000).map(AskState.needsText)
            case .step, .stepByAI:
                .proposed
            case .finger:
                Self.target("Send", x: 46000, y: 45000).map { .ended(.forYourFinger($0, isFoundByAI: true)) }
            case .ended:
                .ended(.nothingFound)
            case .lost:
                .ended(.lost)
            }
        }

        fileprivate var approval: ApprovalSubject? {
            switch self {
            case .step, .stepByAI:
                Self.target("Next Page", x: 46000, y: 45000).flatMap {
                    try? AskStep(app: "Film Studio", target: $0, action: .press, isFoundByAI: self == .stepByAI)
                }.map(ApprovalSubject.askStep)
            case .twoStrips:
                .test
            case .looking, .choose, .text, .finger, .ended, .textTooLong, .lost:
                nil
            }
        }

        private static func target(
            _ name: String,
            kind: AskTargetKind = .button,
            x: UInt16,
            y: UInt16
        ) -> AskTarget? {
            guard let frame = try? PictureFrame(x: x, y: y, width: 8000, height: 4000) else {
                return nil
            }
            return try? AskTarget(name: name, kind: kind, frame: frame, isInWebPage: false)
        }
    }

    private struct AskFixtureScreen: View {
        @State private var store: WorkspaceStore

        init(fixture: AskFixture) {
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            WorkspaceRootView(store: store, observesHardwareInput: false)
        }

        private static func makeStore(for fixture: AskFixture) -> WorkspaceStore {
            let store = ApprovalFixture.makeConnectedStore()
            let id = UUID()
            store.ask.id = id
            store.ask.macName = "Studio Mac"
            store.ask.request = "go to the next page"
            store.ask.isStepApproved = fixture == .lost
            if fixture == .textTooLong {
                store.ask.typed = String(repeating: "Water the plants. ", count: 60)
            }
            if let state = fixture.state {
                store.applyAskControl(.askState(id: id, state))
            }
            if let subject = fixture.approval, let request = try? ApprovalRequest(
                id: UUID(),
                nonce: Data(count: ApprovalRequest.nonceByteCount),
                secondsLeft: 109,
                subject: subject
            ) {
                store.applyApprovalControl(.approvalRequest(request))
                if fixture != .twoStrips {
                    store.openApproval(request.id)
                    store.approvals.problem = nil
                    store.approvals.canApprove = true
                }
            }
            return store
        }
    }
#endif
