import CryptoKit
import Foundation
import TransportCore

/// The first step of a Sign Out that failed. Each later step still runs.
/// `logoutFailed` means the device stays in the admin console of the tailnet.
public enum TailnetSignOutError: Error, Equatable, Sendable {
    case logoutFailed(TailnetDriverError)
    case stateFilesRemain(TailnetDriverError)
    case nodeIDsRemain(NetworkAdapterError)
}

public extension TailnetNodeState {
    /// A node that starts again keeps each tailnet Session. A node that waits on device approval ends it.
    var endsTailnetSessions: Bool {
        switch self {
        case .stopped, .signedOut, .awaitingLogin, .awaitingApproval, .failed:
            true
        case .starting, .running:
            false
        }
    }
}

/// Makes a new state key and saves it in place of the last one, so that a copy of old state files stays unreadable.
public typealias TailnetStateKeyRenewal = @Sendable () throws -> SymmetricKey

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
    private let renewStateKey: TailnetStateKeyRenewal
    private let polling: TailnetStatusPolling
    private let now: @Sendable () -> Date
    private(set) var state: TailnetNodeState = .stopped
    private var subscribers: [UUID: AsyncStream<TailnetNodeState>.Continuation] = [:]
    private var statusSubscribers: [UUID: AsyncStream<TailnetNodeStatus>.Continuation] = [:]
    private var pollTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var lastStartGeneration: UInt64 = 0
    private var isLoggedOutSinceLastStart = false
    private var failedReadsInARow = 0
    private static let failedReadsInARowThatLoseTheNode = 2

    init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        polling: TailnetStatusPolling,
        now: @escaping @Sendable () -> Date = { Date() },
        renewStateKey: @escaping TailnetStateKeyRenewal = { SymmetricKey(size: .bits256) }
    ) {
        self.driver = driver
        self.configuration = configuration
        self.renewStateKey = renewStateKey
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

    func statusUpdates() -> AsyncStream<TailnetNodeStatus> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: TailnetNodeStatus.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        let subscriberID = UUID()
        statusSubscribers[subscriberID] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeStatusSubscriber(subscriberID) }
        }
        return stream
    }

    func start() async throws(TailnetDriverError) {
        guard pollTask == nil else {
            return
        }
        let started = nextGeneration()
        lastStartGeneration = started
        isLoggedOutSinceLastStart = false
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
        let logoutFailure = await logOutUnlessDone()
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

    private func logOutUnlessDone() async -> TailnetDriverError? {
        guard !isLoggedOutSinceLastStart else {
            return nil
        }
        do throws(TailnetDriverError) {
            if pollTask == nil {
                guard mayHoldSavedState() else {
                    throw .notStarted
                }
                try await driver.start(configuration)
            }
            try await driver.logout()
            isLoggedOutSinceLastStart = true
            return nil
        } catch {
            return error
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

    func refreshStatusNow() async {
        guard pollTask != nil else {
            return
        }
        await readStatus(generation: generation)
    }

    func reset() async throws(TailnetDriverError) {
        let resetting = await stopDriver()
        guard lastStartGeneration < resetting else {
            throw .stateUnreadable
        }
        do throws(TailnetDriverError) {
            try eraseState()
        } catch {
            publish(tailnetNodeState(from: .failure(error), now: now()))
            throw error
        }
        publish(.signedOut(.notSignedIn))
    }

    private func stopDriver() async -> UInt64 {
        let stopping = nextGeneration()
        pollTask?.cancel()
        pollTask = nil
        await driver.stop()
        return stopping
    }

    private func nextGeneration() -> UInt64 {
        generation &+= 1
        failedReadsInARow = 0
        return generation
    }

    private func mayHoldSavedState() -> Bool {
        let directory = configuration.stateDirectory
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else {
            return false
        }
        do {
            return try !FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles
            ).isEmpty
        } catch {
            return true
        }
    }

    private func eraseState() throws(TailnetDriverError) {
        let nextKey = try? renewStateKey()
        if let nextKey {
            configuration = TailnetNodeConfiguration(
                nodeName: configuration.nodeName,
                stateDirectory: configuration.stateDirectory,
                stateKey: nextKey
            )
        }
        try removeStateFiles()
        guard nextKey != nil else {
            throw .stateUnreadable
        }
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
        switch statusRead {
        case let .success(status):
            failedReadsInARow = 0
            publish(tailnetNodeState(from: statusRead, now: now()))
            for subscriber in statusSubscribers.values {
                subscriber.yield(status)
            }
            return .succeeded
        case .failure:
            failedReadsInARow += 1
            if failedReadsInARow >= Self.failedReadsInARowThatLoseTheNode {
                publish(tailnetNodeState(from: statusRead, now: now()))
            }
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

    private func removeStatusSubscriber(_ subscriberID: UUID) {
        statusSubscribers.removeValue(forKey: subscriberID)
    }
}
