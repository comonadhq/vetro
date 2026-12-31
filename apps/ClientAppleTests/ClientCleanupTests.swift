import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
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

    @Test("A Delete during a scan goes on after the sheet closes")
    func confirmedDeleteGoesOn() async throws {
        let phone = try await CleanupPhone.connect()
        let scanID = try await phone.deleteDuringAScan()
        await phone.store.closeFreeUpSpace()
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

@Suite("Client Cleanup and App Lock", .timeLimit(.minutes(1)))
@MainActor
struct ClientCleanupLockTests {
    @Test("App Lock drops a Delete that waits for the scan and says so after it [control:client-clean-lock-early]")
    func lockBeforeTheCleanStarts() async throws {
        let phone = try await CleanupPhone.connect(lock: Self.lock())
        let store = phone.store
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(
                rootView: WorkspaceRootView(store: store, observesHardwareInput: false)
            )
            window.makeKeyAndVisible()
            let scanID = try await phone.deleteDuringAScan()
            store.isPlanPagePresented = true
            await store.handleScenePhaseChange(.inactive)
            await store.handleScenePhaseChange(.background)
            #expect(store.faceIDLockController.isLocked)
            try await waitForClientCondition(timeout: .seconds(10), label: "the page of the lock") {
                !store.isPlanPagePresented
            }
            _ = try await phone.finishScan(scanID)
            try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 91)
            #expect(await phone.sent.last == .stop(requestID: scanID))

            await store.handleScenePhaseChange(.active)
            #expect(await store.unlockWithFaceID())
            #expect(store.activeCareSheet == .freeUpSpace)
            #expect(String(localized: CleanupSpeech.caption(for: store.cleanup.model))
                == "Vetro was locked before the cleaning started, so nothing was deleted. Scan again.")
        }
        await store.scanForCleanup()
        #expect(store.cleanup.model.phase == .scanning)
        await phone.end()
    }

    @Test("A Delete that waits behind another message does not go to the Mac after App Lock starts")
    func lockBeforeTheMessageLeaves() async throws {
        let phone = try await CleanupPhone.connect(lock: Self.lock())
        let store = phone.store
        await store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(store.cleanup.scanID))
        let selection = try #require(store.cleanup.model.selection)
        await phone.transport.holdNextSend()
        let first = Task { await store.sendControlMessage(.ping(timestampMs: 92)) }
        try await waitForClientCondition(timeout: .seconds(10), label: "the held message") {
            await phone.transport.isHoldingSend
        }
        let clean = Task { await store.cleanUp(selection) }
        try await phone.wait { $0.isCleaning }
        let lock = store.applyScenePhaseChangeSynchronously(.background)
        await phone.transport.releaseHeldSend()
        await first.value
        await clean.value
        await lock?.value
        #expect(await !phone.sent.contains { if case .clean = $0 { true } else { false } })
        #expect(store.cleanup.model.phase == .failed(.locked))
        await phone.end()
    }

    @Test("A Stop goes to the Mac also when App Lock starts before it leaves [control:client-clean-lock-stop]")
    func stopGoesThroughTheLock() async throws {
        let phone = try await CleanupPhone.connect(lock: Self.lock())
        let store = phone.store
        await store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(store.cleanup.scanID))
        try await store.cleanUp(#require(store.cleanup.model.selection))
        let cleanID = try #require(store.cleanup.requestID)
        await phone.transport.holdNextSend()
        let first = Task { await store.sendControlMessage(.ping(timestampMs: 93)) }
        try await waitForClientCondition(timeout: .seconds(10), label: "the held message") {
            await phone.transport.isHoldingSend
        }
        let stop = Task { await store.stopCleanup() }
        try await waitForClientCondition(timeout: .seconds(10), label: "the Stop") { store.cleanup.isStopping }
        let lock = store.applyScenePhaseChangeSynchronously(.background)
        await phone.transport.releaseHeldSend()
        await first.value
        await stop.value
        await lock?.value
        #expect(store.faceIDLockController.isLocked)
        #expect(await phone.sent.last == .stop(requestID: cleanID))
        #expect(store.cleanup.model.isCleaning)

        let result = try CleanupSamples.result(freed: 1, moved: 0, grown: 1)
        try await phone.receive(.result(requestID: cleanID, result))
        try await phone.wait { $0.phase == .finished(result) }
        await phone.end()
    }

    @Test("With a locked Mac, the phone starts no scan and no clean and says why [control:client-clean-mac-locked]")
    func lockedMacStartsNothing() async throws {
        let phone = try await CleanupPhone.connect()
        let store = phone.store
        await store.openFreeUpSpace()
        _ = try await phone.answerScan(#require(store.cleanup.scanID))
        let selection = try #require(store.cleanup.model.selection)
        let sent = await phone.sent
        store.handleIncomingInputBlock(.screenLocked)
        await store.cleanUp(selection)
        #expect(store.cleanup.model.phase == .failed(.macLocked))
        await store.scanForCleanup()
        #expect(await phone.sent == sent)
        #expect(String(localized: CleanupSpeech.caption(for: store.cleanup.model))
            == "The Mac is locked, so nothing was deleted. Unlock it, then scan again.")

        store.handleIncomingInputBlock(nil)
        await store.scanForCleanup()
        let scanID = try #require(store.cleanup.scanID)
        #expect(await phone.sent.last == .scan(requestID: scanID))
        store.handleIncomingInputBlock(.screenLocked)
        try await phone.receive(.refused(requestID: scanID, .refusedNotReady))
        try await phone.wait { $0.phase == .failed(.macLocked) }
        await phone.end()
    }

    @Test("A Delete during a scan does not start on a Mac that locked itself")
    func lockDuringTheScan() async throws {
        let phone = try await CleanupPhone.connect()
        let scanID = try await phone.deleteDuringAScan()
        phone.store.handleIncomingInputBlock(.screenLocked)
        _ = try await phone.finishScan(scanID)
        try await phone.wait { $0.phase == .failed(.macLocked) }
        #expect(phone.store.cleanup.confirmed == nil)
        #expect(await phone.sent.last == .stop(requestID: scanID))
        await phone.end()
    }

    private static func lock() -> FaceIDLockController {
        let lock = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        return lock
    }
}

@MainActor
struct CleanupPhone {
    let store: WorkspaceStore
    let transport: RecordingCareControlTransport

    static func connect(
        answerLimit: Duration = .seconds(30),
        lifetime: Duration = .seconds(600),
        features: ProtocolFeatureSet = .v1Baseline,
        lock: FaceIDLockController? = nil
    ) async throws -> Self {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore(
            productivityConfig: ClientProductivityConfiguration(
                cleanupAnswerLimit: answerLimit,
                cleanupLifetime: lifetime
            ),
            features: features,
            lock: lock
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

    func deleteDuringAScan() async throws -> UUID {
        await store.openFreeUpSpace()
        let scanID = try #require(store.cleanup.scanID)
        for kind in [CleanupGroupKind.cachesAndLogs, .buildData, .packageCaches] {
            try await receive(.scanEvent(requestID: scanID, .group(CleanupSamples.group(kind))))
        }
        try await wait { $0.hasUsualGroups }
        try await store.cleanUp(#require(store.cleanup.model.selection))
        #expect(await sent.last == .stop(requestID: scanID))
        return scanID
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
