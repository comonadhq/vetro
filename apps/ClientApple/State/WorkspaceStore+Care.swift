import CoreProtocol
import Foundation

enum ClientCareSheet: Equatable, Identifiable, Sendable {
    case cleanup
    case removeApp

    var id: Self {
        self
    }
}

enum PendingCareRequest: Equatable, Sendable {
    case listApps(requestID: UUID)
    case cleanupPreview(requestID: UUID)
    case uninstallPreview(requestID: UUID)
    case cleanupConfirm(requestID: UUID, previewID: UUID)
    case uninstallConfirm(requestID: UUID, previewID: UUID)
    case cancel(requestID: UUID, previewID: UUID, sheet: ClientCareSheet)

    func matchesResult(_ result: CareActionResult, activeSheet: ClientCareSheet) -> Bool {
        switch self {
        case let .listApps(reqID):
            activeSheet == .removeApp && result.requestID == reqID && result.action == .listApps
        case let .cleanupPreview(reqID):
            activeSheet == .cleanup && result.requestID == reqID && result.action == .cleanupPreview
        case let .uninstallPreview(reqID):
            activeSheet == .removeApp && result.requestID == reqID && result.action == .uninstallPreview
        case let .cleanupConfirm(reqID, previewID):
            activeSheet == .cleanup && result.requestID == reqID
                && result.action == .cleanupConfirm && result.previewID == previewID
        case let .uninstallConfirm(reqID, previewID):
            activeSheet == .removeApp && result.requestID == reqID
                && result.action == .uninstallConfirm && result.previewID == previewID
        case let .cancel(reqID, previewID, expectedSheet):
            activeSheet == expectedSheet && result.requestID == reqID
                && result.action == (expectedSheet == .cleanup ? .cleanupCancel : .uninstallCancel)
                && result.previewID == previewID
        }
    }
}

struct ClientCareState: Equatable, Sendable {
    var activeSheet: ClientCareSheet?
    var isLoading = false
    var isConfirming = false
    var pendingRequest: PendingCareRequest?
    var cleanupPreview: CleanupPreviewPayload?
    var installedApps: CareAppList?
    var uninstallPreview: UninstallPreviewPayload?
    var lastResult: CareActionResult?
    var statusMessage: LocalizedStringResource?
}

enum ClientCareCopy {
    static func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    static func denialReasonLabel(_ reason: CareDenialReason) -> LocalizedStringResource {
        switch reason {
        case .vetroHostProtected: "Vetro for Mac cannot be removed remotely"
        case .runningApp: "App is currently open"
        case .systemProtected: "Protected by macOS"
        case .restrictedBundle: "Restricted by macOS"
        case .permissionDenied: "Permission denied by macOS"
        case .appleOwnedPath: "Apple cache or log"
        case .appContainer: "App container kept"
        case .symlink: "Symbolic link skipped"
        case .outsideAllowlist, .notRegularFile, .auditLogProtected,
             .notAppBundle, .disappeared, .walkTimedOut, .removalFailed,
             .inUse, .inCloud, .interrupted:
            extendedDenialLabel(reason)
        }
    }

    static func preservedDataNotice(for kinds: [CarePreservedDataKind]) -> LocalizedStringResource {
        let labels = kinds.map { kind -> String in
            switch kind {
            case .documents: String(localized: "documents")
            case .containers: String(localized: "containers")
            case .caches: String(localized: "caches")
            }
        }
        guard !labels.isEmpty else {
            return "Only the app moves to the Trash."
        }
        let joined = labels.formatted(.list(type: .and))
        return "Only the app moves to the Trash. Your \(joined) stay on this Mac."
    }

    static func statusMessage(for result: CareActionResult) -> LocalizedStringResource {
        switch result.status {
        case .done:
            doneMessage(for: result)
        case .partial:
            """
            Removed \(Int(result.removedCount)) items (\(formatBytes(result.freedBytes))), \
            skipped \(Int(result.totalSkippedCount)).
            """
        case .cancelled:
            "Cancelled. Nothing was removed."
        case .refusedViewOnly:
            ControlRefusal.text
        case .refusedNotReady:
            "The Mac is not ready for this. Wait a moment, then try again."
        case .refusedStalePreview:
            "That preview is no longer the newest one. Refresh and confirm again."
        case .refusedProtected:
            "macOS protects this app. Choose another app."
        case .refusedRunningApp:
            "This app is open on the Mac. Quit it there, then try again."
        case .refusedVetroHost:
            "Vetro cannot remove Vetro for Mac. Remove it on the Mac."
        case .refusedPolicy:
            refusalMessage(for: result.skippedEntries.first?.reason)
        case .failed:
            "The Mac could not finish this. Try again."
        }
    }

    static func refusalMessage(for reason: CareDenialReason?) -> LocalizedStringResource {
        switch reason {
        case .permissionDenied: "The Mac refused this. Check the permissions in Vetro on the Mac."
        case .walkTimedOut: "The Mac needed too much time. Try again."
        case .disappeared, .notAppBundle, .outsideAllowlist: "This app is not on the Mac now. Refresh the list."
        default: "The Mac cannot remove this app. Remove it on the Mac."
        }
    }

    private static func doneMessage(for result: CareActionResult) -> LocalizedStringResource {
        switch result.action {
        case .cleanupConfirm:
            "Removed \(Int(result.removedCount)) items and freed \(formatBytes(result.freedBytes))."
        case .uninstallConfirm:
            "The app is in the Trash of the Mac."
        case .listApps, .cleanupPreview, .cleanupCancel, .uninstallPreview, .uninstallCancel:
            "Completed."
        }
    }

    private static func extendedDenialLabel(_ reason: CareDenialReason) -> LocalizedStringResource {
        switch reason {
        case .outsideAllowlist: "Outside allowed folders"
        case .notRegularFile: "Not a regular file"
        case .auditLogProtected: "Audit log protected"
        case .notAppBundle: "Not an app"
        case .disappeared: "No longer on disk"
        case .walkTimedOut: "Scan time limit reached"
        case .removalFailed: "Could not remove item"
        case .vetroHostProtected, .runningApp, .systemProtected, .restrictedBundle,
             .permissionDenied, .appleOwnedPath, .appContainer, .symlink,
             .inUse, .inCloud, .interrupted:
            "Protected item"
        }
    }
}

extension WorkspaceStore {
    var canControlHostCare: Bool {
        connectionState.isConnected && isEffectiveInputEnabled
    }

    var activeCareSheet: ClientCareSheet? {
        productivity.care.activeSheet
    }

    var careState: ClientCareState {
        productivity.care
    }

    @discardableResult
    func openCleanupSheet() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        advanceCareGeneration()
        productivity.care = ClientCareState(activeSheet: .cleanup)
        return await requestCleanupPreview()
    }

    @discardableResult
    func openRemoveAppSheet() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        advanceCareGeneration()
        productivity.care = ClientCareState(activeSheet: .removeApp)
        return await requestCareAppList()
    }

    @discardableResult
    func requestCleanupPreview() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        let requestID = UUID()
        let generation = productivity.careGeneration
        let pending = PendingCareRequest.cleanupPreview(requestID: requestID)
        productivity.care.isLoading = true
        productivity.care.isConfirming = false
        productivity.care.pendingRequest = pending
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        guard await sendCareControlMessageChecked(
            .requestCarePreview(requestID: requestID, target: .cleanup),
            generation: generation
        ) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func requestCareAppList() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        let requestID = UUID()
        let generation = productivity.careGeneration
        let pending = PendingCareRequest.listApps(requestID: requestID)
        productivity.care.isLoading = true
        productivity.care.isConfirming = false
        productivity.care.uninstallPreview = nil
        productivity.care.pendingRequest = pending
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        guard await sendCareControlMessageChecked(.listCareApps(requestID: requestID), generation: generation) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func requestUninstallPreview(for app: InstalledAppDescriptor) async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        let requestID = UUID()
        let generation = productivity.careGeneration
        let pending = PendingCareRequest.uninstallPreview(requestID: requestID)
        productivity.care.isLoading = true
        productivity.care.isConfirming = false
        productivity.care.pendingRequest = pending
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        guard await sendCareControlMessageChecked(
            .requestCarePreview(
                requestID: requestID,
                target: .uninstall(bundlePath: app.bundlePath)
            ),
            generation: generation
        ) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func confirmCleanupPreview(previewID: UUID) async -> UUID? {
        guard canControlHostCare,
              !productivity.care.isConfirming,
              productivity.care.cleanupPreview?.previewID == previewID
        else {
            return nil
        }
        let requestID = UUID()
        let generation = productivity.careGeneration
        let pending = PendingCareRequest.cleanupConfirm(requestID: requestID, previewID: previewID)
        productivity.care.isConfirming = true
        productivity.care.pendingRequest = pending
        productivity.care.statusMessage = nil
        guard await sendCareControlMessageChecked(
            .confirmCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup),
            generation: generation
        ) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func confirmUninstallPreview(previewID: UUID) async -> UUID? {
        guard canControlHostCare,
              !productivity.care.isConfirming,
              productivity.care.uninstallPreview?.previewID == previewID
        else {
            return nil
        }
        let requestID = UUID()
        let generation = productivity.careGeneration
        let pending = PendingCareRequest.uninstallConfirm(requestID: requestID, previewID: previewID)
        productivity.care.isConfirming = true
        productivity.care.pendingRequest = pending
        productivity.care.statusMessage = nil
        guard await sendCareControlMessageChecked(
            .confirmCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall),
            generation: generation
        ) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func cancelCarePreview(previewID: UUID) async -> UUID? {
        let activeID = productivity.care.cleanupPreview?.previewID ?? productivity.care.uninstallPreview?.previewID
        guard canControlHostCare,
              activeID == previewID,
              !productivity.care.isConfirming,
              let sheet = productivity.care.activeSheet
        else {
            return nil
        }
        let kind: CareOperationKind = sheet == .cleanup ? .cleanup : .uninstall
        let generation = productivity.careGeneration
        productivity.care.cleanupPreview = nil
        productivity.care.uninstallPreview = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        let requestID = UUID()
        let pending = PendingCareRequest.cancel(requestID: requestID, previewID: previewID, sheet: sheet)
        productivity.care.pendingRequest = pending
        guard await sendCareControlMessageChecked(
            .cancelCarePreview(requestID: requestID, previewID: previewID, kind: kind),
            generation: generation
        ) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func closeCareSheet(expectedPreviewID: UUID? = nil) async -> Bool {
        if let expectedPreviewID {
            let activeID = productivity.care.cleanupPreview?.previewID
                ?? productivity.care.uninstallPreview?.previewID
            guard !productivity.care.isConfirming, activeID == expectedPreviewID else {
                return false
            }
        } else if productivity.care == ClientCareState() {
            return false
        }
        let cancelTarget = pendingCancelTarget()
        advanceCareGeneration()
        let cancelGeneration = productivity.careGeneration
        productivity.care = ClientCareState()
        guard canControlHostCare, let cancelTarget else {
            return true
        }
        _ = await sendCareControlMessageChecked(
            .cancelCarePreview(requestID: UUID(), previewID: cancelTarget.previewID, kind: cancelTarget.kind),
            generation: cancelGeneration
        )
        return true
    }

    private func pendingCancelTarget() -> (previewID: UUID, kind: CareOperationKind)? {
        if let cleanupID = productivity.care.cleanupPreview?.previewID {
            return (cleanupID, .cleanup)
        }
        if let uninstallID = productivity.care.uninstallPreview?.previewID {
            return (uninstallID, .uninstall)
        }
        if case let .cancel(_, previewID, sheet) = productivity.care.pendingRequest {
            return (previewID, sheet == .cleanup ? .cleanup : .uninstall)
        }
        return nil
    }

    func clearCareStateForLockOrPolicy() {
        advanceCareGeneration()
        productivity.care = ClientCareState()
    }

    private func advanceCareGeneration() {
        productivity.careGeneration &+= 1
    }

    private func resolveFailedCareSend(expectedPending: PendingCareRequest) {
        guard productivity.care.pendingRequest == expectedPending else {
            return
        }
        productivity.care.pendingRequest = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        if productivity.care.activeSheet != nil {
            productivity.care.statusMessage = "The Mac did not get the request. Try again."
        }
    }

    func handleIncomingCareAppList(_ list: CareAppList) {
        guard canControlHostCare,
              productivity.care.activeSheet == .removeApp,
              productivity.care.pendingRequest == .listApps(requestID: list.requestID)
        else {
            return
        }
        productivity.care.pendingRequest = nil
        productivity.care.isLoading = false
        productivity.care.installedApps = list
    }

    func handleIncomingCarePreview(_ preview: CarePreviewPayload) {
        guard canControlHostCare else {
            return
        }
        switch preview {
        case let .cleanup(payload):
            guard productivity.care.activeSheet == .cleanup,
                  productivity.care.pendingRequest == .cleanupPreview(requestID: payload.requestID)
            else {
                return
            }
            productivity.care.pendingRequest = nil
            productivity.care.isLoading = false
            productivity.care.isConfirming = false
            productivity.care.lastResult = nil
            productivity.care.statusMessage = nil
            productivity.care.cleanupPreview = payload
            productivity.care.uninstallPreview = nil
        case let .uninstall(payload):
            guard productivity.care.activeSheet == .removeApp,
                  productivity.care.pendingRequest == .uninstallPreview(requestID: payload.requestID)
            else {
                return
            }
            productivity.care.pendingRequest = nil
            productivity.care.isLoading = false
            productivity.care.isConfirming = false
            productivity.care.lastResult = nil
            productivity.care.statusMessage = nil
            productivity.care.uninstallPreview = payload
            productivity.care.cleanupPreview = nil
        }
    }

    func handleIncomingCareActionResult(_ result: CareActionResult) {
        guard canControlHostCare,
              let activeSheet = productivity.care.activeSheet,
              let pending = productivity.care.pendingRequest,
              pending.matchesResult(result, activeSheet: activeSheet)
        else {
            return
        }
        productivity.care.pendingRequest = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        productivity.care.lastResult = result
        productivity.care.statusMessage = ClientCareCopy.statusMessage(for: result)

        if result.action == .cleanupConfirm,
           result.previewID == productivity.care.cleanupPreview?.previewID {
            productivity.care.cleanupPreview = nil
        } else if result.action == .uninstallConfirm,
                  result.previewID == productivity.care.uninstallPreview?.previewID {
            let removedPath = productivity.care.uninstallPreview?.bundlePath
            productivity.care.uninstallPreview = nil
            if result.status == .done, let removedPath, let existing = productivity.care.installedApps {
                let remaining = existing.apps.filter { $0.bundlePath != removedPath }
                productivity.care.installedApps = try? CareAppList(
                    requestID: existing.requestID,
                    apps: remaining,
                    omittedAppCount: existing.omittedAppCount,
                    didHitTimeLimit: existing.didHitTimeLimit
                )
            }
        }
    }
}
