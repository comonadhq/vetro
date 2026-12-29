import AppKit
import Commander
import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
final class DesktopSkills {
    struct Added: Equatable, Identifiable {
        let skill: Skill
        let digest: String
        var id: String { skill.id }
    }

    private static let key = "uk.co.comonad.vetro.host.skills"
    static let most = 20

    private let defaults: UserDefaults?
    private let folder: URL?
    private(set) var added: [Added] = []
    private(set) var changed: [String] = []
    private(set) var off: Set<String>
    private(set) var book = SkillBook([])
    var failure: String?

    init(_ defaults: UserDefaults?, folder: URL? = DesktopSkills.home) {
        self.defaults = defaults
        self.folder = defaults == nil ? nil : folder
        off = Set(defaults?.stringArray(forKey: Self.key + ".off") ?? [])
        load()
    }

    static var home: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "uk.co.comonad.vetro.host/Skills", directoryHint: .isDirectory)
    }

    var all: [Skill] { SkillBook.builtIn + added.map(\.skill) }

    func isOn(_ skill: Skill) -> Bool { !off.contains(skill.id) }

    func turn(_ skill: Skill, on: Bool) {
        if on { off.remove(skill.id) } else { off.insert(skill.id) }
        defaults?.set(off.sorted(), forKey: Self.key + ".off")
        refresh()
    }

    static func read(_ url: URL) throws(SkillProblem) -> (skill: Skill, data: Data) {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              size.isRegularFile == true, let bytes = size.fileSize else { throw .unreadable }
        guard bytes <= Skill.largestFile else { throw .tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw .unreadable }
        let skill = try Skill(json: data)
        guard keepsItsSteps(skill) else { throw .step(skill.name) }
        return (skill, data)
    }

    static func keepsItsSteps(_ skill: Skill) -> Bool {
        skill.renderings.allSatisfy { steps in
            (try? DesktopPlan.make(steps.joined(separator: "; ")).steps.map(\.value)) == steps
        }
    }

    func add(_ skill: Skill, from data: Data) {
        failure = nil
        guard keepsNames(skill) else { return }
        guard (try? Skill(json: data)) == skill, Self.keepsItsSteps(skill),
              !SkillBook.builtIn.contains(where: { $0.id == skill.id }) else {
            failure = "Choose a skill with its own ID."
            return
        }
        let others = added.filter { $0.id != skill.id }
        guard others.count < Self.most, let folder else {
            failure = "Remove a skill before you add another."
            return
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: Self.file(skill.id, in: folder), options: .atomic)
        } catch {
            failure = "Vetro could not save this skill."
            return
        }
        changed.removeAll { $0 == skill.id }
        save((others + [Added(skill: skill, digest: Self.digest(data))]).sorted { $0.id < $1.id })
        off.remove(skill.id)
        turn(skill, on: true)
    }

    private func keepsNames(_ skill: Skill) -> Bool {
        guard let wrong = skill.apps.first(where: { SkillAppName($0).isWrong }) else { return true }
        failure = "This file gives the name “\(wrong.name)” to a different app."
        return false
    }

    func remove(_ id: String) {
        guard let folder, added.contains(where: { $0.id == id }) || changed.contains(id) else { return }
        try? FileManager.default.removeItem(at: Self.file(id, in: folder))
        changed.removeAll { $0 == id }
        save(added.filter { $0.id != id })
    }

    private func load() {
        defer { refresh() }
        guard let folder, let digests = defaults?.dictionary(forKey: Self.key) as? [String: String] else { return }
        for (id, digest) in digests.sorted(by: { $0.key < $1.key }).prefix(Self.most) {
            guard let file = try? Self.read(Self.file(id, in: folder)), file.skill.id == id,
                  Self.digest(file.data) == digest else {
                changed.append(id)
                continue
            }
            added.append(Added(skill: file.skill, digest: digest))
        }
    }

    private func save(_ next: [Added]) {
        added = next
        let stored = defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        let kept = stored.filter { changed.contains($0.key) }
        defaults?.set(kept.merging(next.map { ($0.id, $0.digest) }) { $1 }, forKey: Self.key)
        refresh()
    }

    private func refresh() {
        book = SkillBook(all.filter(isOn), languages: Locale.preferredLanguages)
    }

    private static func file(_ id: String, in folder: URL) -> URL {
        folder.appending(path: id + ".json", directoryHint: .notDirectory)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct SkillAppName: Equatable {
    let declared: String
    let bundleID: String
    let real: String?
    private let names: Set<String>

    init(_ app: Skill.App, at url: (String) -> URL? = Self.installed) {
        declared = app.name
        bundleID = app.bundleID
        let place = url(app.bundleID)
        let file = place?.deletingPathExtension().lastPathComponent
        let shown = place.map { FileManager.default.displayName(atPath: $0.path) }
        let info = place.flatMap(Bundle.init(url:))
        let own = ["CFBundleDisplayName", "CFBundleName"].map { info?.object(forInfoDictionaryKey: $0) as? String }
        real = file
        names = Set(([file, shown, shown?.replacing(/\.app$/, with: "")] + own).compactMap { $0?.lowercased() })
    }

    var isWrong: Bool { real != nil && !names.contains(declared.lowercased()) }

    private static func installed(_ bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
}
