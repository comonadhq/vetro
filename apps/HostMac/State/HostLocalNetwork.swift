import Foundation
import NetworkAdapters

enum HostLocalNetwork: Equatable, Sendable {
    case unknown
    case waiting
    case registered
    case refused

    static let answerTime: Duration = .seconds(20)

    func after(_ news: LocalNetworkNews) -> Self {
        switch news {
        case .registered: .registered
        case .denied: self == .refused ? .refused : .waiting
        }
    }

    func afterAnswerTime() -> Self {
        self == .waiting ? .refused : self
    }

    var permission: HostPermissionStatus {
        switch self {
        case .unknown, .waiting: .unchecked
        case .registered: .allowed
        case .refused: .notAllowed
        }
    }
}

extension HostSessionController {
    func noteLocalNetwork(_ news: LocalNetworkNews, epoch: UInt64) {
        guard epoch == hostingEpoch else {
            return
        }
        let next = sharing.localNetwork.after(news)
        guard next != sharing.localNetwork else {
            return
        }
        sharing.localNetwork = next
        localNetworkAnswerTask?.cancel()
        guard next == .waiting else {
            return
        }
        localNetworkAnswerTask = Task { [weak self] in
            try? await Task.sleep(for: HostLocalNetwork.answerTime)
            guard !Task.isCancelled, let self else {
                return
            }
            sharing.localNetwork = sharing.localNetwork.afterAnswerTime()
        }
    }

    func forgetLocalNetwork() {
        localNetworkAnswerTask?.cancel()
        sharing.localNetwork = .unknown
    }

    func askAgainForTheLocalNetwork() async {
        guard [.waiting, .refused].contains(sharing.localNetwork) else {
            return
        }
        await server?.renewAdvertisement()
    }
}
