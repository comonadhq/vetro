import CoreGraphics
import Foundation

enum HostKeeperJob: Equatable, Sendable {
    case watch
    case readScreenAccess
    case reopen(bundle: URL, after: Int32)
    case clearCopy(HostOwnCopy, afterSeconds: Int64)

    private static let screenAccessWord = "screen-access"
    private static let reopenWord = "reopen"
    private static let clearCopyWord = "clear-copy"
    private static let copyLife: ClosedRange<Int64> = 0 ... 600

    init(arguments: [String]) {
        switch arguments.dropFirst().first {
        case Self.screenAccessWord where arguments.count == 2:
            self = .readScreenAccess
        case Self.reopenWord where arguments.count == 4:
            guard let app = Int32(arguments[3]), app > 1 else {
                self = .watch
                return
            }
            self = .reopen(bundle: URL(filePath: arguments[2], directoryHint: .isDirectory), after: app)
        case Self.clearCopyWord where arguments.count == 5:
            guard let change = Int(arguments[3]), let life = Int64(arguments[4]), Self.copyLife.contains(life) else {
                self = .watch
                return
            }
            self = .clearCopy(HostOwnCopy(board: arguments[2], change: change), afterSeconds: life)
        default:
            self = .watch
        }
    }

    var arguments: [String] {
        switch self {
        case .watch: []
        case .readScreenAccess: [Self.screenAccessWord]
        case let .reopen(bundle, app): [Self.reopenWord, bundle.path(percentEncoded: false), String(app)]
        case let .clearCopy(copy, life): [Self.clearCopyWord, copy.board, String(copy.change), String(life)]
        }
    }
}

enum HostReopenAnswer: Equatable, Sendable {
    case wait
    case open
    case leave
}

func hostReopenAnswer(isOldAppGone: Bool, isLockHeld: Bool, isLate: Bool) -> HostReopenAnswer {
    if isOldAppGone, !isLockHeld {
        return .open
    }
    return isLate ? .leave : .wait
}

struct HostKeeperCall: Sendable {
    let executableURL: URL
    var limit: Duration = .seconds(3)

    func status(of job: HostKeeperJob) async -> Int32? {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = job.arguments
        let limit = limit
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
                return
            }
            Task.detached {
                try? await Task.sleep(for: limit)
                if process.isRunning {
                    process.terminate()
                }
            }
        }
    }

    func screenAccess() async -> Bool? {
        switch await status(of: .readScreenAccess) {
        case .some(EXIT_SUCCESS): true
        case .some(EXIT_FAILURE): false
        case .some, .none: nil
        }
    }

    func start(_ job: HostKeeperJob) -> Bool {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = job.arguments
        return (try? process.run()) != nil
    }
}
