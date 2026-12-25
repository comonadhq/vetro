import AskEngine
import Synchronization

final class FixedModel: AskModel {
    let state: AskModelState
    let lists = Mutex<[[String]]>([])
    private let answers: [String?]
    private let failure: AskModelFailure?

    init(_ answers: [String?], state: AskModelState = .ready, failure: AskModelFailure? = nil) {
        self.answers = answers
        self.state = state
        self.failure = failure
    }

    func pick(from names: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        if let failure {
            throw failure
        }
        let turn = lists.withLock {
            $0.append(names)
            return $0.count - 1
        }
        return answers[turn % answers.count]
    }
}
