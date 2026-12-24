import Foundation
import Testing
@testable import VetroClient

@Suite("Widget Snapshot Store and Launch Route")
struct WidgetSnapshotStoreTests {
    @Test(
        "Stable host UUID is deterministic with zero publicKeyHex or secrets [control:widget-snapshot-zero-secrets]"
    )
    func stableHostUUIDAndZeroSecretLeakage() throws {
        let keyA = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let keyAUpper = keyA.uppercased()
        let keyB = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

        let idA1 = WidgetHostSnapshot.stableHostID(forPublicKeyHex: keyA)
        let idA2 = WidgetHostSnapshot.stableHostID(forPublicKeyHex: "  \(keyAUpper)\n")
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: keyB)

        #expect(idA1 == idA2)
        #expect(idA1 != idB)

        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        let groupID = UUID()
        let host = WidgetHostSnapshot(
            id: idA1,
            displayName: "Studio Mac",
            groupID: groupID,
            groupName: "Work",
            powerState: .awake,
            lastConnectedAtUnixSeconds: 1_796_000_000,
            updatedAtUnixSeconds: 1_796_000_100
        )
        let group = WidgetGroupSnapshot(
            id: groupID,
            name: "Work",
            hostCount: 1,
            updatedAtUnixSeconds: 1_796_000_100
        )
        try store.syncWidgetSnapshots(hosts: [host], groups: [group], nowUnixSeconds: 1_796_000_100)

        let rawData = try #require(backend.rawData(forKey: WidgetSnapshotStore.storageKey))
        let rawText = try #require(String(data: rawData, encoding: .utf8))
        #expect(!rawText.lowercased().contains(keyA))
        #expect(!rawText.contains("publicKey"))
        #expect(!rawText.contains("preSharedKey"))
        #expect(!rawText.contains("endpoint"))
        #expect(!rawText.contains("CF_Authorization"))
        #expect(rawText.contains(idA1.uuidString))

        let hostURL = WidgetLaunchRoute.url(for: .host(idA1))
        #expect(!hostURL.absoluteString.lowercased().contains(keyA))
        #expect(try WidgetLaunchRoute.parseLaunchURL(hostURL) == .host(idA1))
    }

    @Test("Failed writes preserve prior snapshots and corrupt JSON recovers [control:widget-snapshot-write-boundary]")
    func writeBoundaryCorruptJSONAndBounds() throws {
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: String(repeating: "a", count: 64))
        let original = WidgetHostSnapshot(
            id: hostID,
            displayName: "Office Mac",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: 100,
            updatedAtUnixSeconds: 200
        )
        try store.syncWidgetSnapshots(hosts: [original], groups: [], nowUnixSeconds: 200)

        backend.setNextWriteError(.writeFailed("simulated disk full"))
        let replacement = WidgetHostSnapshot(
            id: WidgetHostSnapshot.stableHostID(forPublicKeyHex: String(repeating: "b", count: 64)),
            displayName: "New Mac",
            groupID: nil,
            groupName: nil,
            powerState: .unknown,
            lastConnectedAtUnixSeconds: nil,
            updatedAtUnixSeconds: 300
        )
        #expect(throws: WidgetSnapshotError.writeFailed("simulated disk full")) {
            try store.syncWidgetSnapshots(hosts: [replacement], groups: [], nowUnixSeconds: 300)
        }
        #expect(try store.load().hosts == [original])

        let tooManyHosts = (0 ..< (WidgetSnapshotPayload.maxHostCount + 1)).map { index in
            WidgetHostSnapshot(
                id: WidgetHostSnapshot.stableHostID(forPublicKeyHex: String(format: "%064x", index)),
                displayName: "Mac \(index)",
                groupID: nil,
                groupName: nil,
                powerState: .unknown,
                lastConnectedAtUnixSeconds: nil,
                updatedAtUnixSeconds: 400
            )
        }
        #expect(throws: WidgetSnapshotError.tooManyHosts(max: 64, actual: 65)) {
            try store.syncWidgetSnapshots(hosts: tooManyHosts, groups: [], nowUnixSeconds: 400)
        }
        #expect(try store.load().hosts == [original])

        let oversizedHost = WidgetHostSnapshot(
            id: hostID,
            displayName: String(repeating: "X", count: WidgetSnapshotPayload.maxPayloadBytes + 10),
            groupID: nil,
            groupName: nil,
            powerState: .unknown,
            lastConnectedAtUnixSeconds: nil,
            updatedAtUnixSeconds: 500
        )
        #expect(throws: WidgetSnapshotError.self) {
            try store.syncWidgetSnapshots(hosts: [oversizedHost], groups: [], nowUnixSeconds: 500)
        }
        #expect(try store.load().hosts == [original])
    }

    @Test("Corrupt and oversized App Group JSON recover read-only without deleting storage")
    func corruptAndOversizedJSONRecoverCleanly() {
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)

        let corruptBytes = Data("{not valid json".utf8)
        backend.setRawData(corruptBytes, forKey: WidgetSnapshotStore.storageKey)
        #expect(throws: WidgetSnapshotError.corruptPayload("Widget snapshot JSON failed to decode.")) {
            _ = try store.load()
        }
        #expect(store.loadRecovering() == .empty)
        #expect(backend.rawData(forKey: WidgetSnapshotStore.storageKey) == corruptBytes)

        let oversizedBytes = Data(repeating: 0x20, count: WidgetSnapshotPayload.maxPayloadBytes + 1)
        backend.setRawData(oversizedBytes, forKey: WidgetSnapshotStore.storageKey)
        #expect(
            throws: WidgetSnapshotError.payloadTooLarge(
                maxBytes: WidgetSnapshotPayload.maxPayloadBytes,
                actualBytes: WidgetSnapshotPayload.maxPayloadBytes + 1
            )
        ) {
            _ = try store.load()
        }
        #expect(store.loadRecovering() == .empty)
        #expect(backend.rawData(forKey: WidgetSnapshotStore.storageKey) == oversizedBytes)
    }

    @Test("App Group unavailability fails closed without UserDefaults.standard fallback")
    func appGroupUnavailableFailsClosed() {
        let strictBackend = AppGroupWidgetSnapshotBackend(
            suiteIdentifier: "group.uk.co.comonad.vetro.missing",
            makeSuite: { _ in nil },
            allowDebugStandardFallback: false
        )
        let store = WidgetSnapshotStore(backend: strictBackend)
        #expect(throws: WidgetSnapshotError.appGroupUnavailable("group.uk.co.comonad.vetro.missing")) {
            _ = try store.load()
        }
        #expect(throws: WidgetSnapshotError.appGroupUnavailable("group.uk.co.comonad.vetro.missing")) {
            try store.syncWidgetSnapshots(hosts: [], groups: [], nowUnixSeconds: 1)
        }

        let customSuite = WidgetAppGroup.resolvedSuiteIdentifier(configured: "group.com.example.vetro")
        #expect(customSuite == "group.com.example.vetro")
        let unresolvedSuite = WidgetAppGroup.resolvedSuiteIdentifier(configured: "$(VETRO_APP_GROUP_IDENTIFIER)")
        #expect(unresolvedSuite == WidgetAppGroup.defaultSuiteIdentifier)
        let invalidSuite = WidgetAppGroup.resolvedSuiteIdentifier(configured: "uk.co.comonad.vetro")
        #expect(invalidSuite == WidgetAppGroup.defaultSuiteIdentifier)
        let missingSuite = WidgetAppGroup.resolvedSuiteIdentifier(configured: nil)
        #expect(missingSuite == WidgetAppGroup.defaultSuiteIdentifier)
    }

    @Test("Launch URL allowlist refuses bad or disallowed routes [control:widget-invalid-launch-refused]")
    func launchURLAllowlistAndNegativeControls() throws {
        let hostID = UUID()
        let groupID = UUID()
        #expect(try WidgetLaunchRoute.parseLaunchURL(WidgetLaunchRoute.url(for: .host(hostID))) == .host(hostID))
        #expect(try WidgetLaunchRoute.parseLaunchURL(WidgetLaunchRoute.url(for: .group(groupID))) == .group(groupID))
        let clean = WidgetLaunchRoute.url(for: .freeUpSpace(hostID))
        #expect(clean.absoluteString == "vetro://clean?host=\(hostID.uuidString.lowercased())")
        #expect(try WidgetLaunchRoute.parseLaunchURL(clean) == .freeUpSpace(hostID))

        let publicKeyHex = String(repeating: "a", count: 64)
        let disallowedCases: [(String, WidgetLaunchError)] = [
            ("VETRO://connect?host=\(hostID.uuidString)", .unsupportedScheme("VETRO")),
            ("vetro://CONNECT?host=\(hostID.uuidString)", .disallowedAction("CONNECT")),
            ("vetro://%63onnect?host=\(hostID.uuidString)", .disallowedAction("%63onnect")),
            ("vetro://connect:?host=\(hostID.uuidString)", .unexpectedPathComponents),
            ("vetro://@connect?host=\(hostID.uuidString)", .unexpectedPathComponents),
            ("vetro:connect?host=\(hostID.uuidString)", .unexpectedPathComponents),
            ("https://connect?host=\(hostID.uuidString)", .unsupportedScheme("https")),
            ("vetro://pair?host=192.168.1.5&k=\(publicKeyHex)", .disallowedAction("pair")),
            ("vetro://cf-access-callback?token=secret", .disallowedAction("cf-access-callback")),
            ("vetro://connect/extra?host=\(hostID.uuidString)", .unexpectedPathComponents),
            ("vetro://user@connect?host=\(hostID.uuidString)", .unexpectedPathComponents),
            ("vetro://connect:443?host=\(hostID.uuidString)", .unexpectedPathComponents),
            ("vetro://connect?host=\(hostID.uuidString)#frag", .unexpectedFragment),
            ("vetro://connect", .missingIdentifier),
            ("vetro://clean", .missingIdentifier),
            ("vetro://clean?group=\(groupID.uuidString)", .unexpectedQueryItems),
            ("vetro://clean?host=\(hostID.uuidString)&confirm=1", .unexpectedQueryItems),
            ("vetro://connect?host=", .missingIdentifier),
            ("vetro://connect?%68ost=\(hostID.uuidString)", .unexpectedQueryItems),
            ("vetro://connect?host=\(hostID.uuidString)&extra=1", .unexpectedQueryItems),
            ("vetro://connect?host=\(hostID.uuidString)&group=\(groupID.uuidString)", .unexpectedQueryItems),
            ("vetro://connect?other=\(hostID.uuidString)", .unexpectedQueryItems),
            ("vetro://connect?host=\(publicKeyHex)", .invalidIdentifier(publicKeyHex)),
            ("vetro://connect?host=not-a-uuid", .invalidIdentifier("not-a-uuid"))
        ]
        for (rawURL, expectedError) in disallowedCases {
            #expect(throws: expectedError, "Expected \(expectedError) for \(rawURL)") {
                _ = try WidgetLaunchRoute.parseLaunchURL(rawURL)
            }
        }
    }

    @Test("removeHost drops deleted host and updates group counts cleanly")
    func removeHostDropsHostAndUpdatesGroupCount() throws {
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        let groupID = UUID()
        let hostA = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Mac A",
            groupID: groupID,
            groupName: "Home",
            powerState: .awake,
            lastConnectedAtUnixSeconds: 10,
            updatedAtUnixSeconds: 10
        )
        let hostB = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Mac B",
            groupID: groupID,
            groupName: "Home",
            powerState: .awake,
            lastConnectedAtUnixSeconds: 20,
            updatedAtUnixSeconds: 20
        )
        let group = WidgetGroupSnapshot(id: groupID, name: "Home", hostCount: 2, updatedAtUnixSeconds: 20)
        try store.syncWidgetSnapshots(hosts: [hostA, hostB], groups: [group], nowUnixSeconds: 20)

        try store.removeHost(id: hostA.id, nowUnixSeconds: 30)
        let loaded = try store.load()
        #expect(loaded.hosts == [hostB])
        let expectedGroup = WidgetGroupSnapshot(id: groupID, name: "Home", hostCount: 1, updatedAtUnixSeconds: 30)
        #expect(loaded.groups == [expectedGroup])
        #expect(loaded.resolveConfiguredHost(selectedID: hostA.id) == nil)
        #expect(loaded.resolveConfiguredHost(selectedID: hostB.id) == hostB)
        #expect(loaded.resolveConfiguredHost(selectedID: nil) == hostB)
    }

    @Test("boundedForStorage trims long names so removing a Mac always fits within 65536 bytes")
    func boundedForStorageFitsBudgetWithLongNames() throws {
        let longName = String(repeating: "MacName🚀", count: 300)
        let hosts = (0 ..< WidgetSnapshotPayload.maxHostCount).map { idx in
            WidgetHostSnapshot(
                id: WidgetHostSnapshot.stableHostID(forPublicKeyHex: String(format: "%064x", idx)),
                displayName: longName,
                groupID: nil,
                groupName: longName,
                powerState: .unknown,
                lastConnectedAtUnixSeconds: nil,
                updatedAtUnixSeconds: 100
            )
        }
        let bounded = WidgetSnapshotPayload.boundedForStorage(hosts: hosts, groups: [], nowUnixSeconds: 100)
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        try store.save(bounded)
        let raw = try #require(backend.rawData(forKey: WidgetSnapshotStore.storageKey))
        #expect(raw.count <= WidgetSnapshotPayload.maxPayloadBytes)
        #expect(bounded.hosts.count == WidgetSnapshotPayload.maxHostCount)
        #expect(bounded.hosts.allSatisfy { $0.displayName.utf8.count <= WidgetSnapshotPayload.maxDisplayNameBytes })
    }

    @Test("Medium widget includes configured Mac beyond first four and empties when removed")
    func mediumWidgetConfiguredHostSelectionAndRemoval() {
        let hosts = (0 ..< 6).map { idx in
            WidgetHostSnapshot(
                id: WidgetHostSnapshot.stableHostID(forPublicKeyHex: String(format: "%064x", idx + 1)),
                displayName: "Mac \(idx)",
                groupID: nil,
                groupName: nil,
                powerState: .unknown,
                lastConnectedAtUnixSeconds: nil,
                updatedAtUnixSeconds: 100
            )
        }
        let payload = WidgetSnapshotPayload(hosts: hosts, groups: [], updatedAtUnixSeconds: 100)

        let unconfigured = payload.resolveMediumWidgetHosts(selectedID: nil, limit: 4)
        #expect(unconfigured.map(\.id) == hosts.prefix(4).map(\.id))

        let fifth = hosts[4]
        let configuredOutsideTopFour = payload.resolveMediumWidgetHosts(selectedID: fifth.id, limit: 4)
        #expect(configuredOutsideTopFour.map(\.id) == [fifth.id, hosts[0].id, hosts[1].id, hosts[2].id])

        let second = hosts[1]
        let configuredInsideTopFour = payload.resolveMediumWidgetHosts(selectedID: second.id, limit: 4)
        #expect(configuredInsideTopFour.map(\.id) == [second.id, hosts[0].id, hosts[2].id, hosts[3].id])

        let removedID = UUID()
        #expect(payload.resolveConfiguredHost(selectedID: removedID) == nil)
        #expect(payload.resolveMediumWidgetHosts(selectedID: removedID, limit: 4).isEmpty)
    }
}
