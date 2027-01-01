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
            MadeOnce { AskFixtureScreen(fixture: self) }
        }

        fileprivate var state: AskState? {
            switch self {
            case .looking, .twoStrips:
                .looking
            case .choose:
                .choose(
                    [0, 1].compactMap { index in
                        let desktop = SampleDesktop()
                        return Self.target(
                            desktop.tasks[index],
                            kind: .onOffSwitch,
                            around: desktop.frame(ofTask: index)
                        )
                    }
                )
            case .text, .textTooLong:
                Self.target("Search", kind: .field, x: 40000, y: 9000).map(AskState.needsText)
            case .step, .stepByAI:
                .proposed
            case .finger:
                Self.target("Share", kind: .button, around: SampleDesktop().shareButton)
                    .map { .ended(.forYourFinger($0, isFoundByAI: false)) }
            case .ended:
                .ended(.nothingFound)
            case .lost:
                .ended(.lost)
            }
        }

        fileprivate var approval: ApprovalSubject? {
            switch self {
            case .step, .stepByAI:
                Self.target(Self.task, kind: .onOffSwitch, around: SampleDesktop().frame(ofTask: 2)).flatMap {
                    try? AskStep(app: "Trip Plan", target: $0, action: .turnOn, isFoundByAI: self == .stepByAI)
                }.map(ApprovalSubject.askStep)
            case .twoStrips:
                .test
            case .looking, .choose, .text, .finger, .ended, .textTooLong, .lost:
                nil
            }
        }

        fileprivate var request: String {
            switch self {
            case .step, .stepByAI: Self.task.lowercased()
            case .finger: "share"
            case .choose: "show the travel tasks"
            case .looking, .text, .ended, .twoStrips, .textTooLong, .lost: "go to the next page"
            }
        }

        private static let task = SampleDesktop().tasks[2]

        private static func target(_ name: String, kind: AskTargetKind, around place: CGRect) -> AskTarget? {
            let share = CGFloat(PictureFrame.whole)
            let (width, height) = (share / SampleDesktop.size.width, share / SampleDesktop.size.height)
            guard let frame = try? PictureFrame(
                x: UInt16(place.minX * width),
                y: UInt16(place.minY * height),
                width: UInt16(place.width * width),
                height: UInt16(place.height * height)
            ) else {
                return nil
            }
            return try? AskTarget(name: name, kind: kind, frame: frame, isInWebPage: false)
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
            store.ask.request = fixture.request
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
                    if store.needsBiometricCheckForMacAction {
                        store.grantForegroundBiometricTrust()
                    }
                }
            }
            return store
        }
    }
#endif
