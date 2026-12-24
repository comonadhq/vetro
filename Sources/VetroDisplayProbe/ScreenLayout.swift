import Foundation

struct ScreenPlace: Codable, Equatable {
    let id: String
    let isVetro: Bool
    let isMain: Bool
    let mirrors: String?
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let pixelWidth: Int
    let refreshRate: Int

    var line: String {
        let place = "\(width)x\(height) at \(x),\(y), \(pixelWidth) pixels wide, \(refreshRate) Hz"
        let role = [isVetro ? "Vetro Display" : nil, isMain ? "main" : nil, mirrors.map { "mirror of \($0)" }]
        return ([id, place] + role.compactMap(\.self)).joined(separator: ", ")
    }
}

struct ScreenLayout: Codable, Equatable {
    let screens: [ScreenPlace]

    var macScreens: [ScreenPlace] {
        screens.filter { !$0.isVetro }.sorted { $0.id < $1.id }
    }

    var vetroDisplay: ScreenPlace? {
        screens.first(where: \.isVetro)
    }

    var isOnlyVetro: Bool {
        guard let vetroDisplay, vetroDisplay.isMain, vetroDisplay.mirrors == nil else {
            return false
        }
        return macScreens.allSatisfy { $0.mirrors == vetroDisplay.id }
    }

    func differences(from saved: ScreenLayout) -> [String] {
        let old = Dictionary(uniqueKeysWithValues: saved.macScreens.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: macScreens.map { ($0.id, $0) })
        return Set(old.keys).union(new.keys).sorted().compactMap { id in
            old[id] == new[id] ? nil : "was: \(old[id]?.line ?? "not there") | is: \(new[id]?.line ?? "not there")"
        }
    }
}
