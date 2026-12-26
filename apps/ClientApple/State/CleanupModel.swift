import CoreProtocol
import Foundation

enum CleanupProblem: Equatable, Sendable {
    case notSent
    case noAnswer
    case locked
    case macLocked
    case refused(CareActionStatus)
}

struct CleanupSize: Equatable, Sendable {
    var bytes: UInt64 = 0
    var isPartial = false

    var shown: Self {
        Self(bytes: Self.shown(bytes), isPartial: isPartial)
    }

    static func shown(_ bytes: UInt64) -> UInt64 {
        let step: UInt64 = switch bytes {
        case 1_000_000_000_000...: 100_000_000_000
        case 10_000_000_000...: 100_000_000
        case 1_000_000_000...: 10_000_000
        case 1_000_000...: 100_000
        case 1000...: 1000
        default: 1
        }
        return (min(bytes, UInt64(Int64.max)) + step / 2) / step * step
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        let (sum, overflow) = lhs.bytes.addingReportingOverflow(rhs.bytes)
        return Self(bytes: overflow ? .max : sum, isPartial: lhs.isPartial || rhs.isPartial)
    }
}

private struct CleanedBytes: Equatable, Sendable {
    private var closedGroups = CleanupSize()
    private var closedBytes: UInt64 = 0
    private var last: CleanupProgress?

    var shown: CleanupSize {
        allGroups.shown
    }

    private var allGroups: CleanupSize {
        closedGroups + presentGroup
    }

    private var presentGroup: CleanupSize {
        let (bytes, underflow) = (last?.removedBytes ?? 0).subtractingReportingOverflow(closedBytes)
        return CleanupSize(bytes: underflow ? 0 : bytes).shown
    }

    mutating func note(_ progress: CleanupProgress) {
        if let last, last.kind != progress.kind {
            closedGroups = allGroups
            closedBytes = last.removedBytes
        }
        last = progress
    }
}

private struct RememberedChoice: Equatable, Sendable {
    let isOn: Bool
    let fingerprint: UInt64
}

struct CleanupModel: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case scanning
        case ready(previewID: UUID)
        case tooOld
        case cleaning(CleanupProgress?)
        case finished(CleanupResult)
        case failed(CleanupProblem)
    }

    private(set) var phase = Phase.idle
    private(set) var groups: [CleanupGroup] = []
    private(set) var chosen: [CleanupGroupKind: Set<Int>] = [:]
    private var memory: [CleanupGroupKind: [String: RememberedChoice]] = [:]
    private var didStartCleaning = false
    private var cleaned = CleanedBytes()

    private var isWaitingForResult: Bool {
        didStartCleaning && (isCleaning || phase == .failed(.noAnswer))
    }

    var previewID: UUID? {
        if case let .ready(previewID) = phase { previewID } else { nil }
    }

    var canChoose: Bool {
        switch phase {
        case .scanning, .ready: true
        case .idle, .tooOld, .cleaning, .finished, .failed: false
        }
    }

    var hasUsualGroups: Bool {
        guard phase == .scanning else {
            return true
        }
        let arrived = Set(groups.map(\.kind))
        return CleanupGroupKind.allCases.filter(\.appsMakeItAgain).allSatisfy(arrived.contains)
    }

    var arrivedShare: Double {
        Double(groups.count) / Double(CleanupGroupKind.allCases.count)
    }

    var shownGroups: [CleanupGroup] {
        groups.filter { group in
            guard let findings = group.findings else {
                return false
            }
            return !findings.items.isEmpty || findings.skippedCount > 0
        }
    }

    var hasItems: Bool {
        groups.contains { $0.findings?.items.isEmpty == false }
    }

    var kindsWithNoAccess: [CleanupGroupKind] {
        groups.filter { $0.content == .needsFullDiskAccess }.map(\.kind)
    }

    var kindsLeftOut: [CleanupGroupKind] {
        guard previewID != nil || phase == .tooOld else {
            return []
        }
        let scanned = Set(groups.filter(\.isScanned).map(\.kind))
        return CleanupGroupKind.allCases.filter { !scanned.contains($0) }
    }

    var freedSize: CleanupSize {
        chosenSize { $0.ending == .deleted }
    }

    var movedSize: CleanupSize {
        chosenSize { $0.ending == .movedToTrash }
    }

    var cleanedSize: CleanupSize {
        cleaned.shown
    }

    var hasChoice: Bool {
        chosen.values.contains { !$0.isEmpty }
    }

    var chosenKinds: [CleanupGroupKind] {
        groups.map(\.kind).filter { chosen[$0]?.isEmpty == false }
    }

    var selection: CleanupSelection? {
        try? CleanupSelection(chosenKinds.map { kind throws(ProtocolError) in
            try CleanupChoice(kind: kind, itemIndexes: (chosen[kind] ?? []).sorted().map(UInt16.init))
        })
    }

    func findings(of kind: CleanupGroupKind) -> CleanupFindings? {
        groups.first { $0.kind == kind }?.findings
    }

    func mark(of kind: CleanupGroupKind) -> KitCheckMark {
        let count = chosen[kind]?.count ?? 0
        return count == 0 ? .off : count == findings(of: kind)?.items.count ? .on : .mixed
    }

    func isOn(_ index: Int, in kind: CleanupGroupKind) -> Bool {
        chosen[kind]?.contains(index) ?? false
    }

    func fullSize(of kind: CleanupGroupKind) -> CleanupSize {
        (findings(of: kind)?.items ?? []).reduce(CleanupSize()) { $0 + CleanupSize(item: $1).shown }.shown
    }

    func chosenSize(of kind: CleanupGroupKind) -> CleanupSize {
        guard let items = findings(of: kind)?.items else {
            return CleanupSize()
        }
        return (chosen[kind] ?? []).reduce(CleanupSize()) { $0 + CleanupSize(item: items[$1]).shown }.shown
    }

    mutating func startScan() {
        rememberChoice()
        didStartCleaning = false
        phase = .scanning
    }

    mutating func clear() {
        rememberChoice()
        didStartCleaning = false
        phase = .idle
    }

    private mutating func rememberChoice() {
        for group in groups {
            for (index, item) in (group.findings?.items ?? []).enumerated() {
                memory[group.kind, default: [:]][item.path] = RememberedChoice(
                    isOn: isOn(index, in: group.kind),
                    fingerprint: item.fingerprint
                )
            }
        }
        groups = []
        chosen = [:]
    }

    mutating func receive(_ event: CleanupScanEvent) {
        guard phase == .scanning else {
            return
        }
        switch event {
        case .measuring:
            break
        case let .group(group):
            guard !groups.contains(where: { $0.kind == group.kind }) else {
                return
            }
            groups.append(group)
            chosen[group.kind] = firstChoice(in: group)
        case let .ready(previewID, _):
            phase = .ready(previewID: previewID)
        }
    }

    mutating func toggle(_ kind: CleanupGroupKind) {
        guard canChoose, let count = findings(of: kind)?.items.count else {
            return
        }
        let turnsOn = kind.takesWholeGroup && mark(of: kind) != .on
        chosen[kind] = turnsOn ? Set(0 ..< count) : []
    }

    mutating func toggle(_ index: Int, in kind: CleanupGroupKind) {
        guard canChoose, findings(of: kind)?.items.indices.contains(index) == true else {
            return
        }
        chosen[kind, default: []].formSymmetricDifference([index])
    }

    mutating func ageOut() {
        if previewID != nil {
            phase = .tooOld
        }
    }

    mutating func startCleaning() {
        didStartCleaning = true
        cleaned = CleanedBytes()
        phase = .cleaning(nil)
    }

    mutating func receive(_ progress: CleanupProgress) {
        if isWaitingForResult {
            cleaned.note(progress)
            phase = .cleaning(progress)
        }
    }

    mutating func finish(_ result: CleanupResult) {
        if isWaitingForResult {
            rememberChoice()
            phase = .finished(result)
        }
    }

    mutating func fail(_ problem: CleanupProblem) {
        phase = problem == .refused(.refusedStalePreview) ? .tooOld : .failed(problem)
    }

    private func firstChoice(in group: CleanupGroup) -> Set<Int> {
        let items = group.findings?.items ?? []
        let known = memory[group.kind] ?? [:]
        let belongsToPath = group.kind.appsMakeItAgain
        let isGroupOn = belongsToPath && (known.isEmpty || known.values.contains(where: \.isOn))
        return Set(items.indices.filter { index in
            guard let choice = known[items[index].path],
                  belongsToPath || choice.fingerprint == items[index].fingerprint
            else {
                return isGroupOn
            }
            return choice.isOn
        })
    }

    private func chosenSize(where isWanted: (CleanupGroupKind) -> Bool) -> CleanupSize {
        chosenKinds.filter(isWanted).reduce(CleanupSize()) { $0 + chosenSize(of: $1) }.shown
    }
}

extension CleanupSize {
    init(item: CleanupItem) {
        self.init(bytes: item.sizeBytes, isPartial: item.isSizePartial)
    }
}

extension CleanupGroup {
    var findings: CleanupFindings? {
        if case let .found(findings) = content { findings } else { nil }
    }

    var isScanned: Bool {
        guard let findings else {
            return true
        }
        return !findings.didStopEarly || !findings.items.isEmpty || findings.skippedCount > 0
    }
}

extension CleanupGroupKind {
    var takesWholeGroup: Bool {
        self != .largeFiles && self != .otherCaches
    }
}

extension CleanupFindings {
    var skippedCount: Int {
        skipped.count + Int(unlistedSkippedCount)
    }
}
