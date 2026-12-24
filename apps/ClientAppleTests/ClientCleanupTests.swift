import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client Cleanup")
@MainActor
struct ClientCleanupTests {
    @Test("Free Up Space scans at once, and Delete sends exactly the choice [control:client-clean-flow]")
    func scanAndClean() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        #expect(phone.store.activeCareSheet == .freeUpSpace)
        let scanID = try #require(phone.store.cleanup.scanID)
        #expect(await phone.sent.contains(.scan(requestID: scanID)))
        let previewID = try await phone.answerScan(scanID)

        phone.store.toggleCleanupItem(0, in: .cachesAndLogs)
        phone.store.toggleCleanupGroup(.buildData)
        let selection = try #require(phone.store.cleanup.model.selection)
        await phone.store.cleanUp(selection)
        let cleanID = try #require(phone.store.cleanup.requestID)
        #expect(try selection == CleanupSelection([
            CleanupChoice(kind: .cachesAndLogs, itemIndexes: [1]),
            CleanupChoice(kind: .packageCaches, itemIndexes: [0, 1])
        ]))
        #expect(await phone.sent.last == .clean(requestID: cleanID, previewID: previewID, selection))

        let result = try CleanupSamples.result(freed: 5000, moved: 0, grown: 5000)
        try await phone.receive(.result(requestID: cleanID, result))
        try await phone.wait { $0.phase == .finished(result) }
        await phone.end()
    }

    @Test("Delete during a scan stops the scan first and then sends the choice [control:client-clean-early]")
    func deleteDuringAScan() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        let scanID = try #require(phone.store.cleanup.scanID)
        for kind in [CleanupGroupKind.cachesAndLogs, .buildData, .packageCaches] {
            try await phone.receive(.scanEvent(requestID: scanID, .group(CleanupSamples.group(kind))))
        }
        try await phone.wait { $0.hasUsualGroups }
        let selection = try #require(phone.store.cleanup.model.selection)
        await phone.store.cleanUp(selection)
        #expect(await phone.sent.last == .stop(requestID: scanID))
        phone.store.toggleCleanupGroup(.buildData)
        phone.store.toggleCleanupItem(0, in: .cachesAndLogs)
        #expect(phone.store.cleanup.model.selection == selection)

        let previewID = try await phone.finishScan(scanID)
        try await ClientCareTestSupport.waitUntilCareCondition {
            guard case let .clean(_, id, sent) = await phone.sent.last else {
                return false
            }
            return id == previewID && sent == selection
        }
        await phone.end()
    }

    @Test("A Delete during a scan goes on after the sheet closes or the phone locks", arguments: [true, false])
    func confirmedDeleteGoesOn(isLock: Bool) async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        let scanID = try #require(phone.store.cleanup.scanID)
        for kind in [CleanupGroupKind.cachesAndLogs, .buildData, .packageCaches] {
            try await phone.receive(.scanEvent(requestID: scanID, .group(CleanupSamples.group(kind))))
        }
        try await phone.wait { $0.hasUsualGroups }
        try await phone.store.cleanUp(#require(phone.store.cleanup.model.selection))
        if isLock {
            phone.store.hideCleanupForLock()
        } else {
            await phone.store.closeFreeUpSpace()
        }
        #expect(phone.store.activeCareSheet == nil)
        #expect(await phone.sent.last == .stop(requestID: scanID))
        _ = try await phone.finishScan(scanID)
        try await phone.wait { $0.isCleaning }
        await phone.end()
    }

    @Test("Close drops a scan, keeps a list and lets a clean go on [control:client-clean-close]")
    func closeRules() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        let first = try #require(phone.store.cleanup.scanID)
        await phone.store.closeFreeUpSpace()
        #expect(await phone.sent.last == .cancel(requestID: first))
        #expect(phone.store.cleanup.model == CleanupModel())

        await phone.store.openFreeUpSpace()
        let previewID = try await phone.answerScan(#require(phone.store.cleanup.scanID))
        phone.store.toggleCleanupGroup(.trash)
        await phone.store.closeFreeUpSpace()
        await phone.store.openFreeUpSpace()
        #expect(phone.store.cleanup.model.previewID == previewID)
        #expect(phone.store.cleanup.model.mark(of: .trash) == .on)

        try await phone.store.cleanUp(#require(phone.store.cleanup.model.selection))
        let cleanID = try #require(phone.store.cleanup.requestID)
        await phone.store.closeFreeUpSpace()
        #expect(phone.store.activeCareSheet == nil)
        let result = try CleanupSamples.result(freed: 1, moved: 0, grown: 1)
        try await phone.receive(.result(requestID: cleanID, result))
        try await phone.wait { $0.phase == .finished(result) }
        await phone.store.openFreeUpSpace()
        #expect(phone.store.cleanup.model.phase == .finished(result))
        await phone.store.closeFreeUpSpace()
        await phone.store.openFreeUpSpace()
        #expect(phone.store.cleanup.model.phase == .scanning)
        await phone.end()
    }

    @Test("App Lock hides the sheet, keeps a running clean and forgets a list [control:client-clean-lock]")
    func appLock() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(phone.store.cleanup.scanID))
        phone.store.hideCleanupForLock()
        #expect(phone.store.cleanup.model == CleanupModel())

        await phone.store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(phone.store.cleanup.scanID))
        try await phone.store.cleanUp(#require(phone.store.cleanup.model.selection))
        phone.store.hideCleanupForLock()
        #expect(phone.store.activeCareSheet == nil)
        #expect(phone.store.cleanup.model.isCleaning)
        await phone.end()
    }

    @Test("View-Only and the end of the Session forget everything")
    func viewOnlyForgets() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(phone.store.cleanup.scanID))
        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: phone.transport)
        try await phone.wait { $0 == CleanupModel() }
        #expect(phone.store.activeCareSheet == nil)
        await phone.end()
    }

    @Test("A list gets old, and a Mac that says nothing gives a clear state [control:client-clean-time]")
    func timeLimits() async throws {
        let old = try await CleanupPhone.connect(lifetime: .milliseconds(50))
        await old.store.openFreeUpSpace()
        _ = try await old.answerScan(#require(old.store.cleanup.scanID), waits: false)
        try await old.wait { $0.phase == .tooOld }
        await old.end()

        let silent = try await CleanupPhone.connect(answerLimit: .milliseconds(50))
        await silent.store.openFreeUpSpace()
        try await silent.wait { $0.phase == .failed(.noAnswer) }
        await silent.end()

        let lost = try await CleanupPhone.connect()
        await lost.transport.failNextSend()
        await lost.store.openFreeUpSpace()
        #expect(lost.store.cleanup.model.phase == .failed(.notSent))
        await lost.end()
    }

    @Test("When the Mac refuses an old list, the phone asks for a new scan")
    func refusalOfAnOldList() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(phone.store.cleanup.scanID))
        try await phone.store.cleanUp(#require(phone.store.cleanup.model.selection))
        let cleanID = try #require(phone.store.cleanup.requestID)
        try await phone.receive(.refused(requestID: cleanID, .refusedStalePreview))
        try await phone.wait { $0.phase == .tooOld }
        await phone.end()
    }

    @Test("An older Mac gets no request, and the page says to update it [control:client-clean-older-mac]")
    func olderMacGetsNoRequest() async throws {
        let phone = try await CleanupPhone.connect(features: .v1Baseline.subtracting(.groupedCleanup))
        await phone.store.openFreeUpSpace()
        await phone.store.scanForCleanup()
        #expect(phone.store.activeCareSheet == .freeUpSpace)
        #expect(!phone.store.isCleanupKnownToMac)
        #expect(phone.store.cleanup.model.phase == .idle)
        #expect(await phone.sent.isEmpty)
        await phone.end()
    }

    @Test("Answers to other requests change nothing")
    func otherAnswersChangeNothing() async throws {
        let phone = try await CleanupPhone.connect()
        await phone.store.openFreeUpSpace()
        let before = phone.store.cleanup.model
        try await phone.receive(.scanEvent(requestID: UUID(), .group(CleanupSamples.group(.trash))))
        try await phone.receive(.result(requestID: UUID(), CleanupSamples.result(freed: 1, moved: 0, grown: 0)))
        try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 77)
        #expect(phone.store.cleanup.model == before)
        await phone.end()
    }
}

@MainActor
struct CleanupPhone {
    let store: WorkspaceStore
    let transport: RecordingCareControlTransport

    static func connect(
        answerLimit: Duration = .seconds(30),
        lifetime: Duration = .seconds(600),
        features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> Self {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore(
            productivityConfig: ClientProductivityConfiguration(
                cleanupAnswerLimit: answerLimit,
                cleanupLifetime: lifetime
            ),
            features: features
        )
        return Self(store: store, transport: transport)
    }

    var sent: [CleanupMessage] {
        get async {
            await transport.sentControlMessages.compactMap { message in
                if case let .cleanup(cleanup) = message { cleanup } else { nil }
            }
        }
    }

    func receive(_ message: CleanupMessage) async throws {
        try await ClientCareTestSupport.enqueueControl(.cleanup(message), on: transport)
    }

    func answerScan(_ scanID: UUID, waits: Bool = true) async throws -> UUID {
        for kind in CleanupGroupKind.allCases {
            try await receive(.scanEvent(requestID: scanID, .group(CleanupSamples.group(kind))))
        }
        let previewID = try await finishScan(scanID)
        if waits {
            try await wait { $0.previewID == previewID }
        }
        return previewID
    }

    func finishScan(_ scanID: UUID) async throws -> UUID {
        let previewID = UUID()
        let disk = try CleanupDiskSpace(availableBytes: 1, totalBytes: 2)
        try await receive(.scanEvent(requestID: scanID, .ready(previewID: previewID, disk: disk)))
        return previewID
    }

    func wait(_ condition: @escaping @MainActor (CleanupModel) -> Bool) async throws {
        try await ClientCareTestSupport.waitUntilCareCondition { condition(store.cleanup.model) }
    }

    func end() async {
        await store.disconnect(reason: "test complete")
    }
}
