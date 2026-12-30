import Commander
import CoreServices
import Foundation

struct HostFileSearchPort: Sendable {
    struct SearchResult: Equatable, Sendable {
        let candidates: [NamedTargetCandidate]
        let isComplete: Bool
    }

    static let maxScannedEntries = 500
    static let maxSpotlightResults = 100
    static let maxSearchDuration = Duration.milliseconds(600)

    let search: @Sendable (String) async -> SearchResult

    static let live = Self { query in
        let needle = query.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return SearchResult(candidates: [], isComplete: true) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = ["Desktop", "Documents", "Downloads"].map { home.appending(path: $0, directoryHint: .isDirectory) }
        let local = scanDirectories(roots, needle: needle)
        let spotlight = querySpotlight(roots, needle: needle)
        var merged: [NamedTargetCandidate] = []
        var seen: Set<String> = []
        for candidate in local.candidates + spotlight.candidates {
            let key = candidate.path ?? candidate.id
            if seen.insert(key).inserted { merged.append(candidate) }
        }
        return SearchResult(candidates: merged, isComplete: local.isComplete && spotlight.isComplete)
    }

    static func scanDirectories(_ roots: [URL], needle: String) -> SearchResult {
        let manager = FileManager.default
        let deadline = ContinuousClock.now + maxSearchDuration
        var scanned = 0
        var isComplete = true
        var results: [NamedTargetCandidate] = []
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isHiddenKey]
        for root in roots {
            guard ContinuousClock.now < deadline, scanned < maxScannedEntries else {
                isComplete = false
                break
            }
            guard let items = try? manager.contentsOfDirectory(
                at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
            ) else {
                if manager.fileExists(atPath: root.path(percentEncoded: false)) { isComplete = false }
                continue
            }
            for url in items {
                guard ContinuousClock.now < deadline, scanned < maxScannedEntries else {
                    isComplete = false
                    break
                }
                scanned += 1
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true || values?.isHidden == true { continue }
                let path = url.path(percentEncoded: false)
                guard !NamedTargetResolver.isProtectedPath(path) else { continue }
                let title = url.lastPathComponent
                guard NamedTargetResolver.matches(query: needle, title: title) else { continue }
                results.append(NamedTargetCandidate(
                    id: path,
                    title: title,
                    subtitle: root.lastPathComponent,
                    path: path,
                    kind: .finderItem
                ))
            }
        }
        return SearchResult(candidates: results, isComplete: isComplete)
    }

    private static func querySpotlight(_ roots: [URL], needle: String) -> SearchResult {
        let escape: (String) -> String = { raw in
            raw.replacing("\\", with: "\\\\")
                .replacing("\"", with: "\\\"")
                .replacing("*", with: "")
        }
        let tokens = needle.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { escape(String($0)) }
            .filter { !$0.isEmpty }
        let escaped = escape(needle)
        guard !escaped.isEmpty else { return SearchResult(candidates: [], isComplete: true) }
        let predicateText = tokens.count > 1
            ? tokens.map { "kMDItemFSName == \"*\($0)*\"cdw" }.joined(separator: " && ")
            : "kMDItemFSName == \"*\(escaped)*\"cdw"
        let predicate = predicateText as CFString
        guard let query = MDQueryCreate(kCFAllocatorDefault, predicate, nil, nil) else {
            return SearchResult(candidates: [], isComplete: false)
        }
        let scopes = roots.map { $0.path(percentEncoded: false) as CFString } as CFArray
        MDQuerySetSearchScope(query, scopes, 0)
        MDQuerySetMaxCount(query, maxSpotlightResults + 1)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else {
            return SearchResult(candidates: [], isComplete: false)
        }
        let total = MDQueryGetResultCount(query)
        let isComplete = total <= maxSpotlightResults
        let count = min(total, maxSpotlightResults)
        var results: [NamedTargetCandidate] = []
        for index in 0 ..< count {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                  !NamedTargetResolver.isProtectedPath(path) else { continue }
            let url = URL(filePath: path)
            let parentName = url.deletingLastPathComponent().lastPathComponent
            results.append(NamedTargetCandidate(
                id: path,
                title: url.lastPathComponent,
                subtitle: parentName,
                path: path,
                kind: .spotlightFile
            ))
        }
        return SearchResult(candidates: results, isComplete: isComplete)
    }
}

extension DesktopAsk {
    static func namedFileQuery(from words: String) -> String? {
        let plain = FollowUp.withoutOpening(words)
        let pattern = /^(?:find|locate|reveal|show) (?:the )?file (?:named |called )?(.+?)(?: in finder)?[.!?]?$/
        guard let match = plain.wholeMatch(of: pattern.ignoresCase()) else { return nil }
        let query = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        return query.isEmpty ? nil : query
    }

    func resolveNamedFileTarget(
        _ query: String,
        using searchPort: HostFileSearchPort = .live
    ) async -> NamedTargetResolution {
        let result = await searchPort.search(query)
        return NamedTargetResolver.resolve(
            query: query,
            candidates: result.candidates,
            isComplete: result.isComplete,
            limit: max(result.candidates.count, 6)
        )
    }

    func checkNamedFileRequest(
        _ next: Request,
        on mac: HostSessionController,
        using searchPort: HostFileSearchPort? = nil
    ) async -> Bool {
        guard currentScope == nil, let query = Self.namedFileQuery(from: next.words) else { return false }
        let halts = talk.halts
        let resolution = await resolveNamedFileTarget(query, using: searchPort ?? talk.fileSearch)
        guard canContinue(next, on: mac), talk.halts == halts else { return true }
        switch resolution {
        case .none:
            clearPendingFileChoices()
            finish(.nothingFound)
            talk.notice = .missed("No matching file named “\(query)” was found in Desktop, Documents, or Downloads.")
        case let .unique(target):
            clearPendingFileChoices()
            finish(.done)
            talk.notice = .missed("Found “\(target.title)” in \(target.subtitle).")
        case let .ambiguous(matches):
            presentFileChoices(matches, prefix: "Multiple files match “\(query)”", isComplete: true)
        case let .incomplete(matches) where matches.isEmpty:
            clearPendingFileChoices()
            finish(.unclear)
            talk.notice = .missed("Search reached its limit and could not confirm whether “\(query)” exists.")
        case let .incomplete(matches):
            presentFileChoices(matches, prefix: "Search reached its limit for “\(query)”", isComplete: false)
        }
        return true
    }

    private func presentFileChoices(
        _ matches: [NamedTargetCandidate], prefix: String, isComplete: Bool
    ) {
        let shown = Array(matches.prefix(5))
        let numbered = shown.enumerated()
            .map { "\($0.offset + 1). \($0.element.title) (\($0.element.subtitle))" }
            .joined(separator: ", ")
        let extra = matches.count > shown.count ? " (+\(matches.count - shown.count) more)" : ""
        finish(.unclear)
        talk.pendingFileChoices = matches
        talk.pendingFileChoicesComplete = isComplete
        let prompt = isComplete ? "Say “choose one” or name the folder." : "Say “choose one” to confirm a listed file."
        talk.notice = .missed("\(prefix): \(numbered)\(extra). \(prompt)")
    }

    func resolvePendingFileChoice(_ phrase: String, on mac: HostSessionController) -> Bool {
        guard !talk.pendingFileChoices.isEmpty else { return false }
        let choices = talk.pendingFileChoices
        let displayedCount = min(choices.count, 5)
        if case let .select(index) = DesktopVoiceCommands(mac.ask.services.preferences.locale).action(phrase),
           index < displayedCount {
            selectFileChoice(choices[index])
            return true
        }
        if let index = SpokenPlace.index(in: phrase, of: displayedCount), index < displayedCount {
            selectFileChoice(choices[index])
            return true
        }
        switch NamedTargetResolver.disambiguate(
            phrase, among: choices, isComplete: talk.pendingFileChoicesComplete
        ) {
        case let .unique(picked):
            selectFileChoice(picked)
            return true
        case let .ambiguous(tied):
            presentFileChoices(tied, prefix: "Still multiple files", isComplete: true)
            return true
        case let .incomplete(narrowed) where !narrowed.isEmpty:
            presentFileChoices(narrowed, prefix: "Search reached its limit", isComplete: false)
            return true
        case .incomplete, .none:
            clearPendingFileChoices()
            return false
        }
    }

    private func clearPendingFileChoices() {
        talk.pendingFileChoices = []
        talk.pendingFileChoicesComplete = true
    }

    private func selectFileChoice(_ target: NamedTargetCandidate) {
        clearPendingFileChoices()
        finish(.done)
        talk.notice = .missed("Found “\(target.title)” in \(target.subtitle).")
    }
}
