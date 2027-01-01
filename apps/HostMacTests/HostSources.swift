import Foundation

struct HostSources {
    let files: [String: String]

    static func load(from folder: String = "HostMac/UI") throws -> Self {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        return try Self(files: Dictionary(files.map { file in
            try (file.lastPathComponent, String(contentsOf: file, encoding: .utf8))
        }) { $0 + $1 })
    }

    func adding(_ text: String, to file: String) -> Self {
        Self(files: files.merging([file: text]) { $0 + "\n" + $1 })
    }
}

extension HostSources {
    var internalWords: [String] {
        let words = #/
            \b(?:[Tt]ailnet|Client|cloudflared|handshake|payload|endpoint|app\ bundle|API\ token|feed\ URL
            |Data\ Protection\ Keychain|on-device|[Rr]eversible\ steps)\b
        /#
        return files.flatMap { file, source in
            source.split(separator: "\n").filter { !$0.contains("words: [") }
                .flatMap { $0.matches(of: /"((?:[^"\\]|\\.)*)"/) }
                .map { String($0.1) }
                .filter { $0.contains(" ") && $0.firstMatch(of: words) != nil }
                .map { "\(file): \($0)" }
        }
        .sorted()
    }
}

extension HostSources {
    var switchesWithNoSentence: [String] {
        files.filter { $0.key.hasPrefix("Ask") || $0.key.hasPrefix("Desktop") }.flatMap { file, source in
            source.matches(of: /Toggle\(\s*"((?:[^"\\]|\\.)*)"/).compactMap { found -> String? in
                let rest = source[found.range.upperBound...]
                let own = rest.firstRange(of: "Toggle(").map { rest[..<$0.lowerBound] } ?? rest
                return own.contains(".labelsHidden()") ? nil : "\(file): \(found.1)"
            }
        }
        .sorted()
    }
}

extension HostSources {
    var keychainCalls: [String] {
        files.filter { _, source in
            ["SecItem", "SecKeychain"].contains { source.range(of: $0, options: .literal) != nil }
        }
        .flatMap { file, source in
            source.matches(of: /\b(?:SecItem|SecKeychain)[A-Z]\w*/.wordBoundaryKind(.simple))
                .map { "\(file): \($0.output)" }
        }
        .sorted()
    }
}
