import CoreProtocol
import Foundation

enum MenuWordMatch {
    static func rank(of path: [String], for text: String) -> Int? {
        guard !text.contains(MenuCommandName.pathSeparator) else {
            return path.joined(separator: MenuCommandName.pathSeparator) == text ? 0 : nil
        }
        let words = fold(text).split(separator: " ")
        guard let title = path.last.map(fold), !words.isEmpty else {
            return nil
        }
        if title.hasPrefix(words.joined(separator: " ")) {
            return 0
        }
        if words.allSatisfy(title.contains) {
            return 1
        }
        let parents = path.dropLast().map(fold)
        let isFound = words.allSatisfy { word in
            title.contains(word) || parents.contains { $0.contains(word) }
        }
        return isFound ? 2 : nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
