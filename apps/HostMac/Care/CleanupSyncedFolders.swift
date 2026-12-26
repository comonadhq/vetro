import CoreProtocol
import Foundation

struct CleanupSyncedFolders {
    private static let markers: Set<String> = [
        ".csync_journal.db", ".debris", ".dropbox", ".dropbox.cache", ".megaignore", ".nextcloudsync.log",
        ".owncloudsync.log", ".stfolder", ".sync", ".synologyworkingdirectory", ".tmp.drivedownload", ".tmp.driveupload"
    ]
    private static let settingsInHome: Set<String> = [".dropbox", ".sync"]
    private static let databasePrefixes = [".sync_", "._sync_"]
    private static let clientFolders: Set<String> = [
        "box", "box sync", "dropbox", "google drive", "mega", "megasync", "my drive", "nextcloud", "onedrive",
        "owncloud", "pcloud drive", "resilio sync", "seafile", "sync", "synologydrive"
    ]

    private var refusals: [String: CareDenialReason?] = [:]

    static func isClientFolder(_ relativeParts: ArraySlice<String>) -> Bool {
        guard let name = relativeParts.first?.lowercased() else {
            return false
        }
        return clientFolders.contains { name == $0 || name.hasPrefix($0 + " (") || name.hasPrefix($0 + " - ") }
    }

    mutating func refusal(
        for path: String,
        scanner: CleanupScanner,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDenialReason? {
        let folders = scanner.relativeParts(of: path).dropLast()
        if Self.isClientFolder(folders) {
            return .inCloud
        }
        for depth in 0 ... folders.count {
            let folder = scanner.absolutePath(Array(folders.prefix(depth)))
            if refusals[folder] == nil {
                var isSynced = false
                let listing = scanner.files.forEachDirectoryEntry(at: folder, deadline: deadline, now: now) { name in
                    isSynced = isSynced || Self.isMarker(name, isInHome: depth == 0)
                }
                refusals.updateValue(isSynced ? .inCloud : Self.refusal(ofListing: listing), forKey: folder)
            }
            if case let refusal?? = refusals[folder] {
                return refusal
            }
        }
        return nil
    }

    private static func isMarker(_ name: String, isInHome: Bool) -> Bool {
        let lower = name.lowercased()
        let isDatabase = lower.hasSuffix(".db") && databasePrefixes.contains(where: lower.hasPrefix)
        return isDatabase || (markers.contains(lower) && !(isInHome && settingsInHome.contains(lower)))
    }

    private static func refusal(ofListing listing: Result<Bool, CareDenialReason>) -> CareDenialReason? {
        switch listing {
        case .success(false): nil
        case .success(true): .walkTimedOut
        case let .failure(reason): reason
        }
    }
}
