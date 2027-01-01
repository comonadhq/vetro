import Foundation

struct SupportDetail: Equatable, Sendable {
    let text: String
    let atUnixSeconds: Int64
}

extension WorkspaceStore {
    func showProblem(_ message: LocalizedStringResource, causedBy cause: some Any) {
        noteSupportDetail(cause)
        lastErrorMessage = message
    }

    func dismissProblem() {
        lastErrorMessage = nil
    }

    func noteSupportDetail(_ cause: some Any) {
        supportDetail = SupportDetail(text: String(describing: cause), atUnixSeconds: clock())
    }
}
