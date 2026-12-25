import CoreProtocol
import Foundation

struct CleanupTarget: Equatable, Sendable {
    let kind: CleanupGroupKind
    let displayPath: String
    let path: String
    let rootPath: String
    let identity: CareFileIdentity
    let fingerprint: UInt64
    let contentsFingerprint: UInt64?
    let simulatorID: UUID?
}

enum CleanupScanStep: Equatable, Sendable {
    case measuring(CleanupGroupKind, foundBytes: UInt64)
    case group(CleanupGroup, [CleanupTarget])
}

struct CleanupScanLimits: Equatable, Sendable {
    var total: Duration = .seconds(60)
    var eachGroup: Duration = .seconds(20)
    var quietSeconds: TimeInterval = 10 * 60
    var installerAge: TimeInterval = 30 * 86400
    var leftoverAge: TimeInterval = 90 * 86400
    var largeFileBytes: UInt64 = 250_000_000
}

struct CleanupScanner: Sendable {
    let homeDirectoryPath: String
    let auditLogDirectoryPath: String
    let hostBundlePath: String
    let files: any CareFilePort
    let system: any CleanupSystemPort
    var limits = CleanupScanLimits()
    let now: @Sendable () -> ContinuousClock.Instant
    let today: @Sendable () -> Date

    func steps(stop: CareStopSignal) -> AsyncStream<CleanupScanStep> {
        CareWorker.steps(within: limits.total + limits.eachGroup) { report in
            scan(shouldStop: { stop.isRaised }, report: report)
        }
    }

    func scan(shouldStop: @escaping @Sendable () -> Bool, report: (CleanupScanStep) -> Void) {
        let access = system.access(homeDirectoryPath: homeDirectoryPath)
        let homeDevice = homeDevice()
        let end = now() + limits.total
        for kind in CleanupGroupKind.allCases where !shouldStop() {
            guard access.permits(kind) else {
                report(.group(CleanupGroup(kind: kind, content: .needsFullDiskAccess), []))
                continue
            }
            report(.measuring(kind, foundBytes: 0))
            let deadline = min(end, now() + limits.eachGroup)
            let clock: @Sendable () -> ContinuousClock.Instant = { [now] in shouldStop() ? deadline : now() }
            var search = CleanupGroupSearch(
                scanner: self,
                kind: kind,
                homeDevice: homeDevice,
                deadline: deadline,
                clock: clock
            )
            let findings = search.run { bytes in report(.measuring(kind, foundBytes: bytes)) }
            if let group = findings.group {
                report(.group(group, findings.targets))
            }
        }
    }

    func contentRefusal(
        kind: CleanupGroupKind,
        attributes: CareFileAttributes,
        size: CareDirectorySizeResult
    ) -> CareDenialReason? {
        let path = attributes.candidatePath
        if let refusal = CleanupPolicy.programRefusal(for: path, kind: kind, holdsProgram: size.holdsProgram) {
            return refusal
        }
        guard let quietSeconds = limits.quietSeconds(for: kind) else {
            return nil
        }
        if max(size.newestChange, attributes.changedAt) > today().addingTimeInterval(-quietSeconds) {
            return .inUse
        }
        return size.didHitTimeLimit ? .walkTimedOut : nil
    }

    func cloudRefusal(
        for path: String,
        kind: CleanupGroupKind,
        folders: inout CleanupSyncedFolders,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDenialReason? {
        guard kind.ending == .movedToTrash else {
            return nil
        }
        return system.isInCloud(path)
            ? .inCloud
            : folders.refusal(for: path, scanner: self, deadline: deadline, now: now)
    }

    func relativeParts(of path: String) -> [String] {
        let home = CarePathNormalizer.components(of: homeDirectoryPath) ?? []
        return Array((CarePathNormalizer.components(of: path) ?? []).dropFirst(home.count))
    }

    func absolutePath(_ relativeParts: [String]) -> String {
        relativeParts.reduce(homeDirectoryPath, CarePathNormalizer.join)
    }

    func activity() -> CleanupActivity {
        CleanupActivity(system: system, homeDirectoryPath: homeDirectoryPath, hostBundlePath: hostBundlePath)
    }

    func homeDevice() -> UInt64? {
        try? files.attributes(at: homeDirectoryPath, withinRoot: nil).get().identity.device
    }

    func verdict(kind: CleanupGroupKind, attributes: CareFileAttributes, homeDevice: UInt64?) -> CareVerdict {
        CleanupPolicy.verdict(CleanupCandidate(
            kind: kind,
            homeDirectoryPath: homeDirectoryPath,
            candidatePath: attributes.candidatePath,
            resolvedPath: attributes.resolvedPath,
            auditLogDirectoryPath: auditLogDirectoryPath,
            isRegularFile: attributes.isRegularFile,
            isDirectory: attributes.isDirectory,
            isSymlink: attributes.isSymlink,
            hasSymlinkAncestor: attributes.hasSymlinkAncestor,
            isOnHomeDisk: attributes.identity.device == homeDevice,
            isRestricted: attributes.isRestricted,
            isParentWritable: attributes.isParentWritable
        ))
    }
}

private struct CleanupGroupSearch {
    struct Findings {
        let group: CleanupGroup?
        let targets: [CleanupTarget]
    }

    let scanner: CleanupScanner
    let kind: CleanupGroupKind
    let homeDevice: UInt64?
    let deadline: ContinuousClock.Instant
    let clock: @Sendable () -> ContinuousClock.Instant
    var found: [(target: CleanupTarget, item: CleanupItem)] = []
    var skipped: [CareSkippedEntry] = []
    var foundBytes: UInt64 = 0
    var didStopEarly = false
    var syncedFolders = CleanupSyncedFolders()

    mutating func run(progress: (UInt64) -> Void) -> Findings {
        let context = CleanupGroupContext(kind: kind, activity: scanner.activity(), system: scanner.system)
        var lastReport = clock()
        for path in paths() {
            guard clock() < deadline else {
                didStopEarly = true
                break
            }
            examine(path, context: context)
            if clock() - lastReport >= .milliseconds(250) {
                lastReport = clock()
                progress(foundBytes)
            }
        }
        return pack()
    }

    private mutating func paths() -> [String] {
        if kind == .largeFiles {
            return largeFilePaths()
        }
        var paths: [String] = []
        for place in CleanupPlaces.places(for: kind) {
            let folder = scanner.absolutePath(place.folder)
            guard place.reach != .folderItself else {
                paths.append(folder)
                continue
            }
            let listing = scanner.files.forEachDirectoryEntry(at: folder, deadline: deadline, now: clock) { name in
                if name != ".DS_Store", place.covers(place.folder + [name]) {
                    paths.append(CarePathNormalizer.join(folder, name))
                }
            }
            note(listing, at: folder)
        }
        return paths
    }

    private mutating func largeFilePaths() -> [String] {
        let home = scanner.homeDirectoryPath
        let system = scanner.system
        var paths: [String] = []
        let listing = scanner.files.forEachLargeFile(
            below: home,
            atLeast: scanner.limits.largeFileBytes,
            within: CareWalkLimit(deadline: deadline, now: clock),
            enter: { [scanner] relativeParts in
                CleanupPolicy.isOrdinaryFolderPath(relativeParts[...])
                    && !CleanupSyncedFolders.isClientFolder(relativeParts[...])
                    && (relativeParts.count > 2 || !system.isInCloud(scanner.absolutePath(relativeParts)))
            },
            visit: { paths.append($0) }
        )
        note(listing, at: home)
        return paths.filter { !isInPackage($0) }
    }

    private func isInPackage(_ path: String) -> Bool {
        var folder = (path as NSString).deletingLastPathComponent
        while folder.count > scanner.homeDirectoryPath.count {
            if scanner.system.isPackage(folder) {
                return true
            }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return false
    }

    private mutating func note(_ listing: Result<Bool, CareDenialReason>, at folder: String) {
        switch listing {
        case .success(true): didStopEarly = true
        case .success(false), .failure(.disappeared): break
        case let .failure(reason): skip(folder, reason)
        }
    }

    private mutating func skip(_ path: String, _ reason: CareDenialReason) {
        let display = CarePathNormalizer.displayPath(for: path, homeDirectoryPath: scanner.homeDirectoryPath)
        if let entry = try? CareSkippedEntry(path: display, reason: reason) {
            skipped.append(entry)
        }
    }

    private mutating func examine(_ path: String, context: CleanupGroupContext) {
        let attributes: CareFileAttributes
        switch scanner.files.attributes(at: path, withinRoot: scanner.homeDirectoryPath) {
        case .failure(.disappeared): return
        case let .failure(reason): return skip(path, reason)
        case let .success(read): attributes = read
        }
        if case let .deny(reason) = scanner.verdict(kind: kind, attributes: attributes, homeDevice: homeDevice) {
            return reason == .outsideAllowlist ? () : skip(path, reason)
        }
        guard !attributes.isOnlyInCloud else {
            return skip(path, .inCloud)
        }
        let parts = scanner.relativeParts(of: path)
        switch context.fit(of: attributes, at: parts, limits: scanner.limits, today: scanner.today()) {
        case .doesNotBelong: return
        case let .skipped(reason): return skip(path, reason)
        case let .belongs(identity):
            let refusal = scanner.cloudRefusal(
                for: path,
                kind: kind,
                folders: &syncedFolders,
                deadline: deadline,
                now: clock
            ) ?? context.activity.refusal(for: attributes.resolvedPath, kind: kind)
            if let refusal {
                return skip(path, refusal)
            }
            measure(attributes, as: identity)
        }
    }

    private mutating func measure(_ attributes: CareFileAttributes, as item: CleanupItemIdentity) {
        let path = attributes.candidatePath
        let size = scanner.files.size(at: path, deadline: deadline, now: clock)
        let newest = max(size.newestChange, attributes.changedAt)
        let refusal = scanner.contentRefusal(kind: kind, attributes: attributes, size: size)
        if kind == .appLeftovers, refusal != nil || size.hadReadError {
            return
        }
        if let refusal {
            return skip(path, refusal)
        }
        guard size.allocatedBytes > 0 else {
            return
        }
        let display = CarePathNormalizer.displayPath(for: path, homeDirectoryPath: scanner.homeDirectoryPath)
        let contents = CleanupFingerprint.make(of: attributes, contents: size)
        guard let wireItem = try? CleanupItem(
            path: display,
            label: item.label,
            sizeBytes: size.allocatedBytes,
            isSizePartial: size.partialReason != nil,
            changedAtSeconds: UInt64(max(0, (item.lastUse ?? newest).timeIntervalSince1970)),
            fingerprint: contents
        ) else {
            return
        }
        foundBytes = foundBytes.saturatingAdd(size.allocatedBytes)
        found.append((
            CleanupTarget(
                kind: kind,
                displayPath: display,
                path: path,
                rootPath: scanner.homeDirectoryPath,
                identity: attributes.identity,
                fingerprint: CleanupFingerprint.make(of: attributes),
                contentsFingerprint: size.partialReason == nil ? contents : nil,
                simulatorID: item.simulatorID
            ),
            wireItem
        ))
    }

    private func pack() -> Findings {
        let sorted = found.sorted {
            $0.item.sizeBytes == $1.item.sizeBytes
                ? $0.item.path < $1.item.path
                : $0.item.sizeBytes > $1.item.sizeBytes
        }
        var budget = CleanupByteBudget()
        let listed = sorted.prefix(CleanupWireLimits.maxItemsPerGroup).prefix { budget.takes(item: $0.item) }
        let unlisted = sorted.dropFirst(listed.count)
        let sortedSkips = skipped.sorted { $0.path < $1.path }
        let listedSkips = sortedSkips.prefix(CareWireLimits.maxSkippedEntries).prefix { budget.takes(skipped: $0) }
        let findings = try? CleanupFindings(
            items: listed.map(\.item),
            unlistedCount: UInt32(unlisted.count),
            unlistedBytes: unlisted.reduce(0) { $0.saturatingAdd($1.item.sizeBytes) },
            skipped: Array(listedSkips),
            unlistedSkippedCount: UInt32(skipped.count - listedSkips.count),
            didStopEarly: didStopEarly
        )
        return Findings(
            group: findings.map { CleanupGroup(kind: kind, content: .found($0)) },
            targets: listed.map(\.target)
        )
    }
}
