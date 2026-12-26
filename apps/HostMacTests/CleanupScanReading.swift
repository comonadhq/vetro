import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

protocol CleanupScanReading {}

extension CleanupScanReading {
    typealias ScannedGroup = (group: CleanupGroup, targets: [CleanupTarget])

    static var runs: @Sendable (() -> Void) -> Bool {
        { step in step()
            return true
        }
    }

    func scan(_ scanner: CleanupScanner) -> [ScannedGroup] {
        var groups: [ScannedGroup] = []
        scanner.scan(shouldStop: { false }, report: { step in
            if case let .group(group, targets) = step {
                groups.append((group, targets))
            }
        })
        return groups
    }

    func findings(of kind: CleanupGroupKind, in groups: [ScannedGroup]) throws -> CleanupFindings {
        let group = try #require(groups.first { $0.group.kind == kind }?.group)
        guard case let .found(findings) = group.content else {
            throw CocoaError(.fileReadNoPermission)
        }
        return findings
    }

    func reasons(of kind: CleanupGroupKind, in groups: [ScannedGroup]) throws -> [String: CareDenialReason] {
        try Dictionary(uniqueKeysWithValues: findings(of: kind, in: groups).skipped.map { ($0.path, $0.reason) })
    }

    func targets(of kind: CleanupGroupKind, in fixture: CleanMacFixture) -> [CleanupTarget] {
        scan(fixture.scanner()).first { $0.group.kind == kind }?.targets ?? []
    }

    func target(_ path: String, of kind: CleanupGroupKind, in fixture: CleanMacFixture) throws -> CleanupTarget {
        try #require(targets(of: kind, in: fixture).first { $0.displayPath == "~/" + path })
    }
}
