import CoreProtocol
import Darwin
import Foundation

struct FilingRequest: Equatable, Sendable {
    enum Location: String, CaseIterable, Sendable {
        case desktop = "Desktop", documents = "Documents", downloads = "Downloads"

        var directory: FileManager.SearchPathDirectory {
            switch self {
            case .desktop: .desktopDirectory
            case .documents: .documentDirectory
            case .downloads: .downloadsDirectory
            }
        }
    }

    enum Operation: Equatable, Sendable {
        case create
        case gather(String)
        case rename(String)
    }

    let operation: Operation
    let folder: String
    let location: Location?

    var query: String? {
        if case let .gather(query) = operation { return query }
        return nil
    }

    var original: String? {
        if case let .rename(name) = operation { return name }
        return nil
    }

    init?(_ words: String) {
        guard words.utf8.count <= AskWireLimits.maxRequestBytes else { return nil }
        var input = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.last == "." { input.removeLast() }
        let (text, destinationLocation) = Self.splitLocation(input[...])
        let gather = /(?:put|move|group|organize) (?:the )?(.+?) in(?:to)? (?:a )?(?:new )?folder (.+)/
        let new = /(?:create|make) (?:a )?(?:new )?folder (?:called |named )?(.+)/
        let rename = /rename (?:the )?folder (?:named |called )?("[^"]+"|“[^”]+”|.+?) to (.+)/
        let name: String
        if let match = text.wholeMatch(of: gather.ignoresCase()) {
            let (query, sourceLocation) = Self.splitLocation(match.1)
            guard sourceLocation == nil || destinationLocation == nil else { return nil }
            location = sourceLocation ?? destinationLocation
            let terms = Self.unquote(query)
            guard !Self.tokens(terms).isEmpty else { return nil }
            operation = .gather(terms)
            let destination = match.2
            let prefix = ["called ", "named "].first { destination.lowercased().hasPrefix($0) }
            name = Self.unquote(destination.dropFirst(prefix?.count ?? 0))
        } else if let match = text.wholeMatch(of: new.ignoresCase()) {
            location = destinationLocation
            operation = .create
            name = Self.unquote(match.1)
        } else if let match = text.wholeMatch(of: rename.ignoresCase()) {
            location = destinationLocation
            let old = Self.unquote(match.1)
            name = Self.unquote(match.2)
            guard Self.valid(old), old != name else { return nil }
            operation = .rename(old)
        } else {
            return nil
        }
        guard Self.valid(name) else { return nil }
        folder = name
    }

    private static func splitLocation(_ text: Substring) -> (Substring, Location?) {
        let ending = /(.+?) (?:from|on|in) (?:my |the )?([a-z]+)(?: folder)?/
        guard let match = text.wholeMatch(of: ending.ignoresCase()),
              let location = Location.allCases.first(where: { $0.rawValue.lowercased() == match.2.lowercased() })
        else { return (text, nil) }
        return (match.1, location)
    }

    private static func valid(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 180, !name.hasPrefix("."), !name.hasSuffix("."),
              !["called", "named"].contains(name.lowercased()),
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:;\"“”").union(.newlines)) == nil,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.unicodeScalars.contains(where: \.properties.isBidiControl),
              !name.lowercased().contains(" then "),
              !["app", "bundle", "pkg", "workflow", "plugin"].contains((name as NSString).pathExtension.lowercased())
        else { return false }
        return true
    }

    private static func unquote(_ value: Substring) -> String {
        var name = value.trimmingCharacters(in: .whitespaces)
        if name.count >= 2, (name.first == "\"" && name.last == "\"") || (name.first == "“" && name.last == "”") {
            name = String(name.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return name
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    func matches(_ file: String) -> Bool {
        guard let query else { return false }
        let names = Self.tokens(file)
        return Self.tokens(query).allSatisfy { token in
            names.contains(token) || (token.count > 3 && token.last == "s" && names.contains(String(token.dropLast())))
        }
    }
}

enum FilingProblem: Error, Equatable {
    case access, tooMany, noMatches, exists, changed, interrupted

    var message: String {
        switch self {
        case .access: "Choose a local folder you can open and edit."
        case .tooMany: "Choose a smaller folder or narrow your search. Review up to 50 files at once."
        case .noMatches: "No filenames matched every word. Try a different folder or edit your request."
        case .exists: "That name is already in use. Choose a different name or folder."
        case .changed: "The folder or its files changed. Check them in Finder before continuing."
        case .interrupted: "The operation stopped. Check the folder in Finder."
        }
    }
}

struct FilingPlan: Equatable, Sendable {
    struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let birth: timespec

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            birth = info.st_birthtimespec
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.device == rhs.device && lhs.inode == rhs.inode
                && lhs.birth.tv_sec == rhs.birth.tv_sec && lhs.birth.tv_nsec == rhs.birth.tv_nsec
        }
    }

    struct Item: Equatable, Sendable, Identifiable {
        let name: String
        let identity: Identity
        let size: off_t
        let seconds: Int
        let nanos: Int
        var id: String { name }

        init?(_ name: String, in parent: Int32) {
            var info = stat()
            guard !name.hasPrefix("."), !name.contains("/"), name.rangeOfCharacter(from: .controlCharacters) == nil,
                  fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { return nil }
            self.name = name
            identity = Identity(info)
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    let parent: URL
    let request: FilingRequest
    let items: [Item]
    fileprivate let identity: Identity

    struct Original: Equatable, Sendable {
        let identity: Identity
        let seconds: Int
        let nanos: Int

        init(_ name: String, parent: Int32) throws {
            var info = stat()
            guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFDIR else { throw FilingProblem.changed }
            identity = Identity(info)
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    fileprivate let original: Original?

    private static func source(_ request: FilingRequest, in parent: URL, root: FilingDirectory) throws -> Original? {
        guard let name = request.original else { return nil }
        let entry = try Original(name, parent: root.handle)
        let url = parent.appending(component: name, directoryHint: .isDirectory)
        let meta = try url.resourceValues(forKeys: [.isHiddenKey, .isPackageKey, .nameKey])
        guard entry.identity.device == root.identity.device, meta.name == name, meta.isHidden == false,
              meta.isPackage == false else { throw FilingProblem.changed }
        return entry
    }

    var destination: URL { parent.appending(path: request.folder, directoryHint: .isDirectory) }

    @concurrent
    static func inspect(_ request: FilingRequest, in parent: URL) async throws -> Self {
        guard parent.isFileURL,
              try parent.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true else {
            throw FilingProblem.access
        }
        let chosen = parent.path(percentEncoded: false)
        var info = stat()
        guard lstat(chosen, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              let canonical = realpath(chosen, nil) else { throw FilingProblem.access }
        defer { free(canonical) }
        let parent = URL(filePath: String(cString: canonical), directoryHint: .isDirectory)
        let directory = try FilingDirectory(parent)
        guard directory.identity == Identity(info) else { throw FilingProblem.changed }
        guard directory.vacant(request.folder) else { throw FilingProblem.exists }
        let original = try source(request, in: parent, root: directory)
        var items: [Item] = []
        if request.query != nil {
            guard let children = FileManager.default.enumerator(
                at: parent, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            ) else { throw FilingProblem.access }
            for (index, child) in children.enumerated() {
                try Task.checkCancellation()
                guard index < 5000 else { throw FilingProblem.tooMany }
                guard let url = child as? URL, request.matches(url.lastPathComponent),
                      let item = Item(url.lastPathComponent, in: directory.handle) else { continue }
                items.append(item)
                guard items.count <= 50 else { throw FilingProblem.tooMany }
            }
            guard !items.isEmpty else { throw FilingProblem.noMatches }
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return Self(parent: parent, request: request, items: items, identity: directory.identity, original: original)
    }

    func excluding(_ omissions: Set<String>) -> Self? {
        let chosen = items.filter { !omissions.contains($0.name) }
        guard !chosen.isEmpty || request.query == nil else { return nil }
        return Self(parent: parent, request: request, items: chosen, identity: identity, original: original)
    }
}

private final class FilingDirectory {
    let handle: Int32
    let identity: FilingPlan.Identity

    convenience init(_ url: URL) throws {
        try self.init(open(url.path(percentEncoded: false), O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC))
    }

    convenience init(_ name: String, in parent: FilingDirectory) throws {
        try self.init(openat(parent.handle, name, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
    }

    private init(_ handle: Int32) throws {
        guard handle >= 0 else { throw FilingProblem.access }
        var info = stat()
        guard fstat(handle, &info) == 0 else {
            close(handle)
            throw FilingProblem.access
        }
        self.handle = handle
        identity = FilingPlan.Identity(info)
    }

    deinit { close(handle) }

    func vacant(_ name: String) -> Bool {
        var info = stat()
        return fstatat(handle, name, &info, AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT
    }

    func contains(_ item: FilingPlan.Item) -> Bool {
        FilingPlan.Item(item.name, in: handle) == item
    }
}

struct FilingReceipt: Equatable, Sendable {
    let plan: FilingPlan
    private(set) var folder: FilingPlan.Identity?
    private(set) var count = 0

    var canUndo: Bool { folder != nil }
    var complete: Bool { canUndo && count == plan.items.count }

    mutating func advance(undo: Bool) throws {
        let root = try FilingDirectory(plan.parent)
        let name = plan.request.folder
        guard root.identity == plan.identity else { throw FilingProblem.changed }
        if let original = plan.request.original { return try rename(original, in: root, undo: undo) }
        guard let folder else {
            guard !undo, plan.items.allSatisfy(root.contains) else { throw FilingProblem.changed }
            guard mkdirat(root.handle, name, 0o700) == 0 else {
                throw errno == EEXIST ? FilingProblem.exists : FilingProblem.access
            }
            self.folder = try FilingDirectory(name, in: root).identity
            return
        }
        let target = try FilingDirectory(name, in: root)
        guard target.identity == folder else { throw FilingProblem.changed }
        if undo, plan.items.prefix(count).isEmpty {
            guard unlinkat(root.handle, name, AT_REMOVEDIR) == 0 else { throw FilingProblem.changed }
            self.folder = nil
            return
        }
        let index = undo ? count - 1 : count
        guard plan.items.indices.contains(index) else { throw FilingProblem.changed }
        let item = plan.items[index]
        let (from, to) = undo ? (target, root) : (root, target)
        guard from.contains(item), to.vacant(item.name),
              renameatx_np(from.handle, item.name, to.handle, item.name, UInt32(RENAME_EXCL)) == 0,
              to.contains(item), from.vacant(item.name) else { throw FilingProblem.changed }
        count += undo ? -1 : 1
    }

    private mutating func rename(
        _ original: String, in root: FilingDirectory, undo: Bool
    ) throws {
        let before = undo ? plan.request.folder : original
        let after = undo ? original : plan.request.folder
        guard undo == canUndo, let stamp = plan.original,
              try FilingPlan.Original(before, parent: root.handle) == stamp, root.vacant(after),
              renameatx_np(root.handle, before, root.handle, after, UInt32(RENAME_EXCL)) == 0,
              try FilingPlan.Original(after, parent: root.handle) == stamp, root.vacant(before) else {
            throw FilingProblem.changed
        }
        folder = undo ? nil : stamp.identity
    }

    func verifyUndo() throws {
        let root = try FilingDirectory(plan.parent)
        if let name = plan.request.original {
            guard root.identity == plan.identity, let stamp = plan.original, folder == stamp.identity,
                  try FilingPlan.Original(plan.request.folder, parent: root.handle) == stamp,
                  root.vacant(name) else { throw FilingProblem.changed }
            return
        }
        let target = try FilingDirectory(plan.request.folder, in: root)
        guard root.identity == plan.identity, target.identity == folder,
              plan.items.prefix(count).allSatisfy({ target.contains($0) && root.vacant($0.name) }),
              try FileManager.default.contentsOfDirectory(atPath: plan.destination.path).count == count else {
            throw FilingProblem.changed
        }
    }
}
