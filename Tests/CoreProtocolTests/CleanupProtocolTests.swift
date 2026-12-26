import CoreProtocol
import Foundation
import Testing

@Suite("Cleanup Protocol Tests")
struct CleanupProtocolTests {
    @Test("A scan and a clean keep their exact bytes [control:cleanup-wire]")
    func requestsKeepTheirBytes() throws {
        #expect(try ControlMessage.cleanup(.scan(requestID: requestID)).encode() == Data([60, 1] + idBytes))
        let selection = try CleanupSelection([
            CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0, 2]),
            CleanupChoice(kind: .largeFiles, itemIndexes: [499])
        ])
        let clean = ControlMessage.cleanup(.clean(requestID: requestID, previewID: requestID, selection))
        let choices: [UInt8] = [2, 1, 0, 2, 0, 0, 0, 2, 9, 0, 1, 1, 0xF3]
        #expect(try clean.encode() == Data([60, 3] + idBytes + idBytes + choices))
        let item = try CleanupItem(path: "~/a", sizeBytes: 1, changedAtSeconds: 2, fingerprint: 3)
        let group = try CleanupGroup(kind: .largeFiles, content: .found(CleanupFindings(items: [item])))
        let zeros = [UInt8](repeating: 0, count: 7)
        let numbers = zeros + [1, 0] + zeros + [2] + zeros + [3]
        let listed = Data([60, 2] + idBytes + [2, 9, 1, 0, 1, 0, 3]) + Data("~/a".utf8) + Data([0] + numbers)
        #expect(try ControlMessage.cleanup(.scanEvent(requestID: requestID, .group(group))).encode()
            == listed + Data(count: 19))
        #expect(try ControlMessage.openApps(.quit(requestID: requestID, processID: 258)).encode()
            == Data([61, 3] + idBytes + [0, 0, 1, 2]))
    }

    @Test("Each cleanup message comes back as it was, and a shorter or longer one is refused")
    func messagesComeBack() throws {
        for message in try sampleMessages() {
            let bytes = try message.encode()
            #expect(try ControlMessage.decode(bytes) == message)
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(bytes.dropLast())) }
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(bytes + [0]) }
        }
    }

    @Test("Only groups that apps make again are on at the start [control:cleanup-default-groups]")
    func defaultGroups() {
        #expect(CleanupGroupKind.allCases.filter(\.appsMakeItAgain) == [.cachesAndLogs, .buildData, .packageCaches])
        #expect(CleanupGroupKind.allCases.filter { $0.ending == .movedToTrash }
            == [.oldInstallers, .appLeftovers, .otherCaches, .largeFiles])
    }

    @Test("Values outside the limits are refused [control:cleanup-wire-limits]")
    func valuesOutsideTheLimits() throws {
        #expect(throws: ProtocolError.self) { _ = try CleanupChoice(kind: .trash, itemIndexes: []) }
        #expect(throws: ProtocolError.self) { _ = try CleanupChoice(kind: .trash, itemIndexes: [2, 1]) }
        #expect(throws: ProtocolError.self) { _ = try CleanupChoice(kind: .trash, itemIndexes: [1, 1]) }
        #expect(throws: ProtocolError.self) { _ = try CleanupChoice(kind: .trash, itemIndexes: [500]) }
        #expect(throws: ProtocolError.self) { _ = try CleanupSelection([]) }
        let choice = try CleanupChoice(kind: .trash, itemIndexes: [0])
        #expect(throws: ProtocolError.self) { _ = try CleanupSelection([choice, choice]) }
        #expect(throws: ProtocolError.self) {
            _ = try CleanupProgress(kind: .trash, doneItems: 2, totalItems: 1, removedBytes: 0)
        }
        #expect(throws: ProtocolError.self) { _ = try CleanupDiskSpace(availableBytes: 2, totalBytes: 1) }

        let items = try (0 ... CleanupWireLimits.maxItemsPerGroup).map { try item("~/Library/Caches/\($0)") }
        #expect(try CleanupFindings(items: items.dropLast()).items.count == CleanupWireLimits.maxItemsPerGroup)
        #expect(throws: ProtocolError.self) { _ = try CleanupFindings(items: items) }
        #expect(throws: ProtocolError.self) { _ = try CleanupFindings(items: [items[0], items[0]]) }
    }

    @Test("A group above 60 KiB is not sent")
    func largeGroupIsNotSent() throws {
        let long = String(repeating: "a", count: 200)
        let items = try (0 ..< 400).map { try item("~/Library/Caches/\(long)-\($0)") }
        let group = try CleanupGroup(kind: .cachesAndLogs, content: .found(CleanupFindings(items: items)))
        #expect(throws: ProtocolError.valueOutOfRange("care message exceeds 61440 bytes")) {
            _ = try ControlMessage.cleanup(.scanEvent(requestID: requestID, .group(group))).encode()
        }
    }

    @Test("Each side takes only messages of the other side, after both agree on bit 16 [control:cleanup-direction]")
    func directionAndFeature() throws {
        #expect(ProtocolFeatureSet.groupedCleanup.rawValue == UInt64(1) << 16)
        for message in try sampleMessages() {
            let isFromClient = switch message {
            case let .cleanup(cleanup): cleanup.isFromClient
            case let .openApps(openApps): openApps.isFromClient
            default: false
            }
            var receiver = try machine(role: isFromClient ? .host : .client)
            #expect(try receiver.handleIncomingFrame(frame(message)) == .acceptControl(message))
            var sender = try machine(role: isFromClient ? .client : .host)
            #expect(throws: ProtocolError.self) { _ = try sender.handleIncomingFrame(frame(message)) }
            var older = try machine(
                role: isFromClient ? .host : .client,
                features: .v1Baseline.subtracting(.groupedCleanup)
            )
            #expect(throws: ProtocolError.invalidState(expected: "groupedCleanup", actual: "featureNotNegotiated")) {
                _ = try older.handleIncomingFrame(frame(message))
            }
        }
    }

    private let requestID = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    private let idBytes: [UInt8] = Array(1 ... 16)

    private func item(_ path: String) throws -> CleanupItem {
        try CleanupItem(path: path, sizeBytes: 4096, changedAtSeconds: 1_700_000_000, fingerprint: 5)
    }

    private func sampleMessages() throws -> [ControlMessage] {
        try sampleCleanupMessages().map(ControlMessage.cleanup) + sampleOpenAppsMessages().map(ControlMessage.openApps)
    }

    private func sampleCleanupMessages() throws -> [CleanupMessage] {
        let skipped = try CareSkippedEntry(path: "~/Library/Caches/com.example.open", reason: .runningApp)
        let simulator = try CleanupItem(
            path: "~/Library/Developer/CoreSimulator/Devices/A",
            label: "iPhone, iOS 27.3",
            sizeBytes: 3_000_000_000,
            isSizePartial: true,
            changedAtSeconds: 1_700_000_000,
            fingerprint: .max
        )
        let findings = try CleanupFindings(
            items: [simulator, item("~/Library/Developer/CoreSimulator/Devices/B")],
            unlistedCount: 4,
            unlistedBytes: 5000,
            skipped: [skipped],
            unlistedSkippedCount: 6,
            didStopEarly: true
        )
        let disk = try CleanupDiskSpace(availableBytes: 10, totalBytes: 20)
        let trash = try CleanupGroupResult(
            kind: .trash,
            removedCount: 2,
            removedBytes: 300,
            kept: [skipped],
            unlistedKeptCount: 1
        )
        let selection = try CleanupSelection([CleanupChoice(kind: .simulators, itemIndexes: [0, 1])])
        return try [
            .scan(requestID: requestID),
            .scanEvent(requestID: requestID, .measuring(.buildData, foundBytes: 77)),
            .scanEvent(requestID: requestID, .group(CleanupGroup(kind: .simulators, content: .found(findings)))),
            .scanEvent(requestID: requestID, .group(CleanupGroup(kind: .trash, content: .needsFullDiskAccess))),
            .scanEvent(requestID: requestID, .ready(previewID: requestID, disk: disk)),
            .clean(requestID: requestID, previewID: requestID, selection),
            .progress(requestID: requestID, CleanupProgress(
                kind: .buildData, doneItems: 1, totalItems: 2, removedBytes: 5
            )),
            .result(requestID: requestID, CleanupResult(
                previewID: requestID,
                end: .stoppedByPerson,
                groups: [trash],
                diskBefore: disk,
                diskAfter: CleanupDiskSpace(availableBytes: 12, totalBytes: 20)
            )),
            .stop(requestID: requestID),
            .cancel(requestID: requestID),
            .refused(requestID: requestID, .refusedStalePreview)
        ]
    }

    private func sampleOpenAppsMessages() throws -> [OpenAppsMessage] {
        let app = try OpenApp(
            processID: 42,
            name: "Editor",
            bundleID: "com.example.editor",
            memoryBytes: 9,
            canQuit: true
        )
        let agent = try OpenApp(processID: 43, name: "Agent", bundleID: nil, memoryBytes: 8, canQuit: false)
        return try [
            .list(requestID: requestID),
            .apps(requestID: requestID, OpenAppList([app, agent])),
            .quit(requestID: requestID, processID: 42),
            .quitResult(requestID: requestID, .stillOpen),
            .refused(requestID: requestID, .refusedViewOnly)
        ]
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func machine(
        role: SessionRole,
        features: ProtocolFeatureSet = .v1Baseline
    ) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        let greeting: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: features))
        _ = try machine.handleIncomingFrame(frame(greeting))
        return machine
    }
}
