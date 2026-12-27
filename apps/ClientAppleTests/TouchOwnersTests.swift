import Foundation
import Testing
@testable import VetroClient

@Suite("One owner for each touch")
struct TouchOwnersTests {
    private static let table: [TouchOwner: [TouchOwner]] = [
        .picture: [.picture, .trackpad, .keys],
        .trackpad: [.picture, .trackpad, .keys],
        .keys: [.picture, .trackpad, .keys, .simulatorFingers, .pencil, .gamepad],
        .simulatorFingers: [.keys, .simulatorFingers],
        .pencil: [.pencil],
        .gamepad: [.keys, .gamepad]
    ]

    @Test(
        "A touch that is down decides which other touch can start, and it keeps its owner [control:touch-pairs]",
        arguments: TouchOwner.allCases, TouchOwner.allCases
    )
    func pairsKeepTheirOwner(first: TouchOwner, second: TouchOwner) {
        var owners = TouchOwners()
        #expect(start(first, as: 1, in: &owners) == first)
        let canStart = Self.table[first]?.contains(second) == true
        #expect(start(second, as: 2, in: &owners) == (canStart ? second : nil))
        #expect(owners.owner(of: 1) == first)
        #expect(owners.end(1).owner == first)
        #expect(owners.owner(of: 2) == (canStart ? second : nil))
        #expect(owners.end(2).owner == (canStart ? second : nil))
        #expect(owners.owner(of: 2) == nil)
    }

    @Test("While the Pencil is down or near, no finger starts on any surface [control:touch-palm]")
    func noFingerStartsBesideThePencil() {
        for surface in TouchSurface.allCases {
            for tool in [PictureTool.pencil, .simulatorFingers, nil] {
                var owners = TouchOwners()
                #expect(owners.start(1, isPencil: false, on: surface, with: tool, isPencilInUse: true) == nil)
                #expect(owners.start(2, isPencil: true, on: surface, with: tool, isPencilInUse: true) != nil)
                #expect(owners.hasPencil)
            }
        }
        var owners = TouchOwners()
        #expect(owners.start(1, isPencil: false, on: .picture, with: .pencil, isPencilInUse: false) == nil)
        #expect(owners.start(2, isPencil: false, on: .trackpad, with: .pencil, isPencilInUse: false) == nil)
        #expect(owners.start(3, isPencil: false, on: .keys, with: .pencil, isPencilInUse: false) == .keys)
    }

    @Test("In each order of touches, an owner stays until the lift or the end of its tool [control:touch-laws]")
    func ownersNeverChange() {
        var random = SeededGenerator(seed: 20_261_225)
        for _ in 0 ..< 400 {
            var owners = TouchOwners()
            var known: [Int: TouchOwner?] = [:]
            for _ in 0 ..< 30 {
                let id = Int.random(in: 0 ..< 6, using: &random)
                switch Int.random(in: 0 ..< 8, using: &random) {
                case 0 ..< 4 where known[id] == nil:
                    let owner = TouchOwner.allCases.randomElement(using: &random) ?? .keys
                    known[id] = .some(start(owner, as: id, in: &owners))
                case 4 ..< 7:
                    let expected = known.removeValue(forKey: id).flatMap(\.self)
                    #expect(owners.end(id).owner == expected)
                case 7:
                    let gone = TouchOwner.allCases.randomElement(using: &random) ?? .keys
                    owners.drop([gone])
                    known = known.mapValues { $0 == gone ? nil : $0 }
                default: break
                }
                for (id, owner) in known {
                    #expect(owners.owner(of: id) == owner)
                }
                let active = known.values.compactMap(\.self)
                #expect(active.allSatisfy { first in active.allSatisfy(first.permits) })
            }
        }
    }

    private func start(_ owner: TouchOwner, as id: Int, in owners: inout TouchOwners) -> TouchOwner? {
        let (surface, tool): (TouchSurface, PictureTool?) = switch owner {
        case .picture: (.picture, nil)
        case .trackpad: (.trackpad, nil)
        case .keys: (.keys, nil)
        case .simulatorFingers: (.picture, .simulatorFingers)
        case .pencil: (.picture, .pencil)
        case .gamepad: (.gamepad, nil)
        }
        return owners.start(
            id,
            isPencil: owner == .pencil,
            on: surface,
            with: tool,
            isPencilInUse: owners.hasPencil
        )
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
