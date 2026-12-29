import Foundation

struct ModelLibrary: Sendable {
    let base: URL
    init(base: URL = ModelDownload.root.appending(path: ModelRelease.fileName)) {
        self.base = base
    }

    private var receipt: URL { base.appendingPathExtension("release") }
    private var pending: URL { base.appendingPathExtension("pending") }

    private func record(_ url: URL) -> ModelRelease? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let count = attributes[.size] as? Int, count <= 1024,
              let data = try? Data(contentsOf: url),
              let release = try? JSONDecoder().decode(ModelRelease.self, from: data),
              release.supersedes(.original) else { return nil }
        return release
    }

    var current: ModelDownload {
        guard let release = record(receipt) else { return ModelDownload(file: base) }
        return item(release)
    }

    var staged: ModelDownload? {
        guard let release = record(pending), release.supersedes(current.release) else { return nil }
        return item(release)
    }

    func item(_ release: ModelRelease) -> ModelDownload {
        ModelDownload(file: base.appendingPathExtension(release.digest), release: release)
    }

    func begin(_ release: ModelRelease) throws -> ModelDownload {
        guard release.supersedes(current.release), current.installed else { throw ModelError.invalidFile }
        if let previous = staged, previous.release != release { try previous.remove() }
        try JSONEncoder().encode(release).write(to: pending, options: .atomic)
        return item(release)
    }

    func activate(_ release: ModelRelease, replacing prior: ModelDownload) throws {
        guard current.release == prior.release, let staged, staged.release == release, staged.installed
        else { throw ModelError.invalidFile }
        try Task.checkCancellation()
        try JSONEncoder().encode(release).write(to: receipt, options: .atomic)
        try? FileManager.default.removeItem(at: pending)
        try? prior.remove()
    }

    func discard() throws {
        try staged?.remove()
        if FileManager.default.fileExists(atPath: pending.path) { try FileManager.default.removeItem(at: pending) }
    }

    func remove() throws {
        try discard()
        try current.remove()
        if FileManager.default.fileExists(atPath: receipt.path) { try FileManager.default.removeItem(at: receipt) }
        try ModelDownload(file: base).remove()
    }
}
