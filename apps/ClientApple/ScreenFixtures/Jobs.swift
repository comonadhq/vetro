#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum JobFixture: View {
        case running
        case asks
        case question
        case questionRequest
        case openOnly
        case done
        case inWindows

        var body: some View {
            MadeOnce { JobFixtureScreen(fixture: self) }
        }

        static let dialogID = UUID()

        fileprivate var phase: JobPhase? {
            switch self {
            case .running, .inWindows:
                .running(.percent(45))
            case .asks, .question, .questionRequest:
                Self.asks(.buttons([
                    try? DialogButton(title: "Replace", isEnabled: true),
                    try? DialogButton(title: "Keep Both", isEnabled: true),
                    try? DialogButton(title: "Cancel", isEnabled: true)
                ].compactMap(\.self)))
            case .openOnly:
                Self.asks(.openOnly(.needsMore))
            case .done:
                .ended(.finished)
            }
        }

        private static func asks(_ choices: DialogChoices) -> JobPhase? {
            (try? JobDialog(
                id: dialogID,
                title: "“Four Days by the Sea” already exists. Do you want to replace it?",
                message: "A folder with this name is already in “Pictures”. The replaced folder goes away.",
                choices: choices
            )).map(JobPhase.asks)
        }
    }

    private struct JobFixtureScreen: View {
        let fixture: JobFixture
        @State private var store: WorkspaceStore

        init(fixture: JobFixture) {
            self.fixture = fixture
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            WorkspaceRootView(store: store, observesHardwareInput: false)
                .task {
                    if fixture == .inWindows {
                        store.displayFocusState.isDisplayFocusSheetPresented = true
                    }
                }
        }

        private static func makeStore(for fixture: JobFixture) -> WorkspaceStore {
            let store = ApprovalFixture.makeConnectedStore(
                desktop: SampleDesktop(order: [.budget, .tripPlan, .photos])
            )
            let id = UUID()
            guard let phase = fixture.phase,
                  let state = try? JobState(id: id, app: "Photos", title: "Export of 48 Photos", phase: phase)
            else {
                return store
            }
            store.jobs.macName = "Studio Mac"
            store.jobs.board.follow(id)
            store.applyJobControl(.jobState(state))
            if [.question, .questionRequest, .openOnly].contains(fixture) {
                store.openJobQuestion()
            }
            if fixture == .questionRequest, let request = try? ApprovalRequest(
                id: UUID(),
                nonce: Data(count: ApprovalRequest.nonceByteCount),
                secondsLeft: 109,
                subject: .test
            ) {
                store.applyApprovalControl(.approvalRequest(request))
            }
            return store
        }
    }
#endif
