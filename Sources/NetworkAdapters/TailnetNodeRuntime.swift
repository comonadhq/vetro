import Foundation
import TransportCore

/// The first step of a Sign Out that failed. Each later step still runs.
/// `logoutFailed` means the device stays in the admin console of the tailnet.
public enum TailnetSignOutError: Error, Equatable, Sendable {
    case logoutFailed(TailnetDriverError)
    case stateFilesRemain(TailnetDriverError)
    case nodeIDsRemain(NetworkAdapterError)
}

struct TailnetStatusPolling: Sendable {
    static let standard = TailnetStatusPolling(interval: .seconds(2), maxBackoff: .seconds(60))

    let interval: Duration
    let maxBackoff: Duration
}

func tailnetNodeState(from read: Result<TailnetNodeStatus, TailnetDriverError>, now: Date) -> TailnetNodeState {
    let status: TailnetNodeStatus
    switch read {
    case let .success(success):
        status = success
    case .failure(.notStarted), .failure(.peerNotFound), .failure(.relayFailed):
        return .stopped
    case .failure(.stateUnreadable):
        return .failed(.stateUnreadable)
    case let .failure(.library(code, _)):
        return .failed(.library(code: code))
    }
    switch status.backendState {
    case .noState, .stopped:
        return .stopped
    case .starting:
        return .starting
    case .needsMachineAuth:
        return .awaitingApproval
    case .needsLogin:
        let isKeyExpired = status.selfNode?.keyExpiry.map { $0 <= now } ?? false
        let reason: TailnetSignedOutReason = isKeyExpired ? .keyExpired : .notSignedIn
        guard let signInURL = status.signInURL else {
            return .signedOut(reason)
        }
        return .awaitingLogin(signInURL, reason: reason)
    case .running:
        guard let node = status.selfNode else {
            return .starting
        }
        return .running(node)
    }
}

actor TailnetNodeRuntime {
    private enum ReadOutcome {
        case succeeded
        case failed
        case superseded
    }

    private let driver: any TailnetNodeDriver
    private var configuration: TailnetNodeConfiguration
    private let polling: TailnetStatusPolling
    private let now: @Sendable () -> Date
    private(set) var state: TailnetNodeState = .stopped
    private var subscribers: [UUID: AsyncStream<TailnetNodeState>.Continuation] = [:]
    private var pollTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        polling: TailnetStatusPolling,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.driver = driver
        self.configuration = configuration
        self.polling = polling
        self.now = now
    }

    func stateUpdates() -> AsyncStream<TailnetNodeState> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: TailnetNodeState.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        let subscriberID = UUID()
        continuation.yield(state)
        subscribers[subscriberID] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(subscriberID) }
        }
        return stream
    }

    func start() async throws(TailnetDriverError) {
        guard pollTask == nil else {
            return
        }
        generation &+= 1
        let started = generation
        try await driver.start(configuration)
        guard await readStatus(generation: started) != .superseded, pollTask == nil else {
            return
        }
        pollTask = makePollTask(generation: started)
    }

    func signIn() async throws(TailnetDriverError) {
        try await start()
        guard pollTask != nil else {
            return
        }
        let signingIn = generation
        try await driver.beginInteractiveLogin()
        await readStatus(generation: signingIn)
    }

    func logOut() async throws(TailnetDriverError) {
        let loggingOut = generation
        try await driver.logout()
        await readStatus(generation: loggingOut)
    }

    func signOut() async throws(TailnetSignOutError) {
        let logoutFailure: TailnetDriverError?
        do throws(TailnetDriverError) {
            try await driver.logout()
            logoutFailure = nil
        } catch {
            logoutFailure = error
        }
        let removalFailure: TailnetDriverError?
        do throws(TailnetDriverError) {
            try await reset()
            removalFailure = nil
        } catch {
            removalFailure = error
        }
        if let logoutFailure {
            throw .logoutFailed(logoutFailure)
        }
        if let removalFailure {
            throw .stateFilesRemain(removalFailure)
        }
    }

    func rename(to nodeName: TailnetNodeName) {
        configuration = TailnetNodeConfiguration(
            nodeName: nodeName,
            stateDirectory: configuration.stateDirectory,
            stateKey: configuration.stateKey
        )
    }

    func stop() async {
        let stopping = await stopDriver()
        guard stopping == generation else {
            return
        }
        publish(.stopped)
    }

    func reset() async throws(TailnetDriverError) {
        let resetting = await stopDriver()
        guard resetting == generation else {
            return
        }
        try removeStateFiles()
        publish(.signedOut(.notSignedIn))
    }

    private func stopDriver() async -> UInt64 {
        generation &+= 1
        let stopping = generation
        pollTask?.cancel()
        pollTask = nil
        await driver.stop()
        return stopping
    }

    private func removeStateFiles() throws(TailnetDriverError) {
        let fileManager = FileManager.default
        let directory = configuration.stateDirectory
        guard fileManager.fileExists(atPath: directory.path(percentEncoded: false)) else {
            return
        }
        do {
            for file in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                try fileManager.removeItem(at: file)
            }
        } catch {
            throw .stateUnreadable
        }
    }

    private func makePollTask(generation polled: UInt64) -> Task<Void, Never> {
        let polling = polling
        return Task { [weak self] in
            var delay = polling.interval
            while true {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
                guard let self else {
                    return
                }
                switch await self.readStatus(generation: polled) {
                case .succeeded:
                    delay = polling.interval
                case .failed:
                    delay = min(delay * 2, polling.maxBackoff)
                case .superseded:
                    return
                }
            }
        }
    }

    @discardableResult
    private func readStatus(generation reading: UInt64) async -> ReadOutcome {
        let statusRead: Result<TailnetNodeStatus, TailnetDriverError>
        do throws(TailnetDriverError) {
            statusRead = try await .success(driver.status())
        } catch {
            statusRead = .failure(error)
        }
        guard reading == generation else {
            return .superseded
        }
        publish(tailnetNodeState(from: statusRead, now: now()))
        switch statusRead {
        case .success:
            return .succeeded
        case .failure:
            return .failed
        }
    }

    private func publish(_ next: TailnetNodeState) {
        state = next
        for subscriber in subscribers.values {
            subscriber.yield(next)
        }
    }

    private func removeSubscriber(_ subscriberID: UUID) {
        subscribers.removeValue(forKey: subscriberID)
    }
}
