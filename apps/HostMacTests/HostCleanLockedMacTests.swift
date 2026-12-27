import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Clean a Locked Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostCleanLockedMacTests {
    private static let cache = "Library/Caches/com.example.tool"

    @Test("A locked Mac starts no scan and no clean, and it starts them after the unlock [control:clean-locked-start]")
    func lockedMacStartsNothing() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        mac.fixture.power.setScreenLocked(true)
        let caches = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])])
        #expect(try await mac.refusal(of: caches, previewID: scan.previewID) == .refusedNotReady)
        let requestID = UUID()
        try await mac.send(.scan(requestID: requestID))
        #expect(try await mac.next(for: requestID) == .refused(requestID: requestID, .refusedNotReady))
        #expect(mac.fixture.exists(Self.cache + "/deep/item.bin"))
        #expect(mac.records(of: "cleanup_confirm").map(\.result) == ["refused_not_ready"])

        mac.fixture.power.setScreenLocked(false)
        let result = try await mac.clean(scan, [.cachesAndLogs: ["~/" + Self.cache]])
        #expect(result.end == .finished)
        #expect(!mac.fixture.exists(Self.cache))
        await mac.end()
    }

    @Test("A scan that runs sends no more names after the Mac locks itself [control:clean-locked-scan]")
    func runningScanSendsNoMoreNames() async throws {
        let mac = try await CleanMacSession.start()
        let goOn = DispatchSemaphore(value: 0)
        mac.fixture.system.change { $0.beforeSimulators = { _ = goOn.wait(timeout: .now() + 30) } }
        let requestID = UUID()
        try await mac.send(.scan(requestID: requestID))

        var sentGroups: [CleanupGroupKind] = []
        var end: CleanupMessage?
        while end == nil {
            switch try await mac.next(for: requestID) {
            case let .scanEvent(_, .group(group)):
                sentGroups.append(group.kind)
                if group.kind == .deviceSupport {
                    mac.fixture.power.setScreenLocked(true)
                    goOn.signal()
                }
            case .scanEvent(_, .measuring): continue
            case let last: end = last
            }
        }

        #expect(sentGroups == [.cachesAndLogs, .buildData, .packageCaches, .deviceSupport])
        #expect(end == .refused(requestID: requestID, .refusedNotReady))
        await mac.end()
    }

    @Test("A clean that runs goes on when the Mac locks itself [control:clean-locked-running]")
    func runningCleanGoesOn() async throws {
        let mac = try await CleanMacSession.start()
        let power = mac.fixture.power
        mac.fixture.system.change { $0.beforeDelete = { power.setScreenLocked(true) } }
        let result = try await mac.clean(mac.scan(), [
            .simulators: ["~/" + CleanMacFixture.devices + CleanMacFixture.shutDownSimulator.uuidString],
            .trash: ["~/.Trash/Old Report"]
        ])

        #expect(power.isScreenLocked())
        #expect(result.end == .finished)
        #expect(result.groups.map(\.removedCount) == [1, 1])
        await mac.end()
    }
}
