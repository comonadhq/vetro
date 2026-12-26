import CoreFoundation
import CoreGraphics
import Foundation

enum StoreSentence: String, CaseIterable {
    case asks
    case desk
    case draw
    case fold
    case game
    case hand
    case keys
    case macs
    case photos
    case privacy
    case sideBySide
    case space
    case touch
    case widget
    case windows
}

struct StoreWords {
    private let sentences: [String: String]

    init(file: URL) throws {
        sentences = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        let known = Set(StoreSentence.allCases.map(\.rawValue))
        let wrong = known.symmetricDifference(sentences.keys).sorted()
        guard wrong.isEmpty else {
            let keys = wrong.joined(separator: ", ")
            throw MediaError(description: "\(file.path()) does not have exactly the known keys. Look at \(keys)")
        }
    }

    func text(of sentence: StoreSentence) throws -> String {
        guard let text = sentences[sentence.rawValue], !text.isEmpty else {
            throw MediaError(description: "no text for the key \(sentence.rawValue)")
        }
        return text
    }
}

struct FittedText {
    let lines: [String]
    let size: CGFloat

    private static let weight = DesktopCanvas.Weight.bold
    private static let smallestShare: CGFloat = 0.6

    init(_ text: String, width: CGFloat, size wanted: CGFloat) throws {
        for step in 0 ... 20 {
            let size = wanted * (1 - CGFloat(step) * (1 - Self.smallestShare) / 20)
            if let lines = Self.lines(of: text, width: width, size: size) {
                (self.lines, self.size) = (lines, size)
                return
            }
        }
        throw MediaError(description: "this sentence is too long for two lines: \(text)")
    }

    private static func lines(of text: String, width: CGFloat, size: CGFloat) -> [String]? {
        let length = { (line: String) in DesktopCanvas.width(of: line, size: size, weight: weight) }
        guard length(text) > width else {
            return [text]
        }
        let pairs = breaks(in: text).map { index in
            [String(text[..<index]), String(text[index...])].map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let widest = { (pair: [String]) in pair.map(length).max() ?? 0 }
        let fitting = pairs.filter { widest($0) <= width }
        let clauses = fitting.filter { $0[0].last?.isPunctuation == true }
        return (clauses.isEmpty ? fitting : clauses).min { widest($0) < widest($1) }
    }

    private static func breaks(in text: String) -> [String.Index] {
        let whole = CFRange(location: 0, length: text.utf16.count)
        let tokens = CFStringTokenizerCreate(nil, text as CFString, whole, kCFStringTokenizerUnitLineBreak, nil)
        var breaks: [String.Index] = []
        while CFStringTokenizerAdvanceToNextToken(tokens) != [] {
            let token = CFStringTokenizerGetCurrentTokenRange(tokens)
            if token.location > 0 {
                breaks.append(String.Index(utf16Offset: token.location, in: text))
            }
        }
        return breaks
    }
}
