import Foundation

enum OwnNames {
    static let all = ["CFBundleDisplayName", "CFBundleName"].compactMap {
        Bundle.main.object(forInfoDictionaryKey: $0) as? String
    }

    static func areIn(_ texts: [String]) -> Bool {
        texts.contains { text in all.contains { text.localizedCaseInsensitiveContains($0) } }
    }
}
