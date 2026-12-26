import CoreProtocol
import Foundation
import UniformTypeIdentifiers

@MainActor
protocol ClientPhotoItem {
    var name: String? { get }
    var types: [String] { get }
    func copyFile(ofType type: String, into folder: URL, load: FileLoad) async throws -> URL
}

struct PickedPhoto: ClientPhotoItem {
    let provider: NSItemProvider

    var name: String? {
        provider.suggestedName
    }

    var types: [String] {
        provider.registeredTypeIdentifiers
    }

    func copyFile(ofType type: String, into folder: URL, load: FileLoad) async throws -> URL {
        try await provider.copyFile(ofType: type, into: folder, load: load)
    }
}

enum PhotoFiles {
    static let livePhoto = "com.apple.live-photo-bundle"
    static let livePhotoNotes = "metadata.plist"

    static func bestType(of types: [String]) -> String? {
        guard !types.contains(livePhoto) else {
            return livePhoto
        }
        let order: [UTType] = [.movie, .rawImage, .heic, .heif, .png, .jpeg, .image]
        for wanted in order {
            if let type = types.first(where: { UTType($0)?.conforms(to: wanted) == true }) {
                return type
            }
        }
        return nil
    }

    static func fileName(suggested: String?, loaded: String) -> String {
        let loadedEnding = (loaded as NSString).pathExtension
        let forbidden = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let safe = (suggested ?? loaded).unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }.joined()
        let name = String(safe.drop { $0 == "." || $0 == " " })
        let nameEnding = (name as NSString).pathExtension
        let keepsEnding = !loadedEnding.isEmpty && nameEnding.caseInsensitiveCompare(loadedEnding) == .orderedSame
        let ending = keepsEnding ? nameEnding : loadedEnding
        let suffix = ending.isEmpty ? "" : ".\(ending)"
        var stem = keepsEnding ? (name as NSString).deletingPathExtension : name
        let limit = TransferBasename.maxBytes - suffix.utf8.count
        while !stem.isEmpty, stem.precomposedStringWithCanonicalMapping.utf8.count > limit {
            stem.removeLast()
        }
        return (stem.isEmpty ? "Photo" : stem) + suffix
    }

    static func contents(of url: URL, suggested: String?) throws -> [URL] {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        let files = isFolder.boolValue
            ? try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != livePhotoNotes }
            .sorted { isMovie($0) == isMovie($1) ? $0.lastPathComponent < $1.lastPathComponent : isMovie($1) }
            : [url]
        return try files.map { file in
            let name = fileName(
                suggested: isFolder.boolValue ? nil : suggested,
                loaded: file.lastPathComponent
            )
            let target = file.deletingLastPathComponent().appending(path: name)
            if target != file {
                try FileManager.default.moveItem(at: file, to: target)
            }
            return target
        }
    }

    static func parts(of files: [URL]) -> [ClientPhotoPart] {
        let sizes = files.map { file in
            UInt64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        let total = sizes.reduce(0, +)
        var before: UInt64 = 0
        return sizes.enumerated().map { index, bytes in
            defer { before += bytes }
            return ClientPhotoPart(
                bytesBefore: before,
                bytes: bytes,
                totalBytes: total,
                isLast: index == sizes.count - 1
            )
        }
    }

    private static func isMovie(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }
}
