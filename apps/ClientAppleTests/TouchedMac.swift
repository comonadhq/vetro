import CoreProtocol
import Testing
@testable import VetroClient

enum TouchedMac: CaseIterable, Sendable {
    case older
    case current

    var features: ProtocolFeatureSet {
        self == .older ? .v1Baseline.subtracting(.touchContent) : .v1Baseline
    }

    @MainActor
    func saysThatTheThingMoves(to store: WorkspaceStore) throws {
        if self == .current {
            try store.applyKindAnswer(.movable, number: #require(store.pictureTouch.sequence?.number))
        }
    }
}
