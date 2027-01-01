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
