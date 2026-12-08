import CoreProtocol
import Foundation

enum ClientCareSheet: Equatable, Identifiable, Sendable {
    case cleanup
    case removeApp

    var id: Self {
        self
    }
}

struct ClientCareState: Equatable, Sendable {
    var activeSheet: ClientCareSheet?
    var isLoading = false
    var isConfirming = false
    var pendingRequestID: UUID?
    var cleanupPreview: CleanupPreviewPayload?
    var installedApps: CareAppList?
    var uninstallPreview: UninstallPreviewPayload?
    var lastResult: CareActionResult?
    var statusMessage: String?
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

    static func denialReasonLabel(_ reason: CareDenialReason) -> String {
        switch reason {
        case .vetroHostProtected: "Vetro Host cannot be removed remotely"
        case .runningApp: "App is currently open"
        case .systemProtected: "Protected by macOS"
        case .restrictedBundle: "Restricted by macOS"
        case .permissionDenied: "Permission denied by macOS"
        case .appleOwnedPath: "Apple cache or log"
        case .appContainer: "App container kept"
        case .symlink: "Symbolic link skipped"
        case .outsideAllowlist, .notRegularFile, .auditLogProtected,
             .notAppBundle, .disappeared, .walkTimedOut, .removalFailed:
            extendedDenialLabel(reason)
        }
    }

    static func preservedDataNotice(for kinds: [CarePreservedDataKind]) -> String {
        let labels = kinds.map { kind -> String in
            switch kind {
            case .documents: "documents"
            case .containers: "containers"
            case .caches: "caches"
            }
        }
        guard !labels.isEmpty else {
            return "Only the app bundle moves to the Trash."
        }
        let joined = labels.count > 1
            ? labels.dropLast().joined(separator: ", ") + ", and " + (labels.last ?? "")
            : (labels.first ?? "")
        return "Only the app bundle moves to the Trash. Your \(joined) stay on this Mac."
    }

    static func statusMessage(for result: CareActionResult) -> String {
        switch result.status {
        case .done:
            doneMessage(for: result)
        case .partial:
            "Removed \(result.removedCount) item\(result.removedCount == 1 ? "" : "s") "
                + "(\(formatBytes(result.freedBytes))), skipped \(result.totalSkippedCount)."
        case .cancelled:
            "Cancelled. Nothing was removed."
        case .refusedViewOnly:
            "Mac care requires full control."
        case .refusedNotReady:
            "This Mac is not ready for that care action."
        case .refusedStalePreview:
            "That preview is no longer the newest one. Refresh and confirm again."
        case .refusedProtected:
            "Protected macOS apps cannot be removed."
        case .refusedRunningApp:
            "Quit this app on the Mac before removing it."
        case .refusedVetroHost:
            "Vetro Host cannot be removed remotely."
        case .refusedPolicy:
            "macOS or Vetro policy refused this request."
        case .failed:
            "The Mac could not finish that care request."
        }
    }

    private static func doneMessage(for result: CareActionResult) -> String {
        switch result.action {
        case .cleanupConfirm:
            "Removed \(result.removedCount) item\(result.removedCount == 1 ? "" : "s") "
                + "and freed \(formatBytes(result.freedBytes))."
        case .uninstallConfirm:
            "Moved app bundle to the Trash on this Mac."
        case .listApps, .cleanupPreview, .cleanupCancel, .uninstallPreview, .uninstallCancel:
            "Completed."
        }
    }

    private static func extendedDenialLabel(_ reason: CareDenialReason) -> String {
        switch reason {
        case .outsideAllowlist: "Outside allowed folders"
        case .notRegularFile: "Not a regular file"
        case .auditLogProtected: "Audit log protected"
        case .notAppBundle: "Not an app bundle"
        case .disappeared: "No longer on disk"
        case .walkTimedOut: "Scan time limit reached"
        case .removalFailed: "Could not remove item"
        case .vetroHostProtected, .runningApp, .systemProtected, .restrictedBundle,
             .permissionDenied, .appleOwnedPath, .appContainer, .symlink:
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
        productivity.care = ClientCareState(activeSheet: .cleanup)
        return await requestCleanupPreview()
    }

    @discardableResult
    func openRemoveAppSheet() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        productivity.care = ClientCareState(activeSheet: .removeApp)
        return await requestCareAppList()
    }

    @discardableResult
    func requestCleanupPreview() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        let requestID = UUID()
        productivity.care.isLoading = true
        productivity.care.isConfirming = false
        productivity.care.pendingRequestID = requestID
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        await sendControlMessage(.requestCarePreview(requestID: requestID, target: .cleanup))
        return requestID
    }

    @discardableResult
    func requestCareAppList() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        let requestID = UUID()
        productivity.care.isLoading = true
        productivity.care.isConfirming = false
        productivity.care.uninstallPreview = nil
        productivity.care.pendingRequestID = requestID
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        await sendControlMessage(.listCareApps(requestID: requestID))
        return requestID
    }

    @discardableResult
    func requestUninstallPreview(for app: InstalledAppDescriptor) async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        let requestID = UUID()
        productivity.care.isLoading = true
        productivity.care.isConfirming = false
        productivity.care.pendingRequestID = requestID
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        await sendControlMessage(.requestCarePreview(
            requestID: requestID,
            target: .uninstall(bundlePath: app.bundlePath)
        ))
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
        productivity.care.isConfirming = true
        productivity.care.pendingRequestID = requestID
        productivity.care.statusMessage = nil
        await sendControlMessage(.confirmCarePreview(requestID: requestID, previewID: previewID))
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
        productivity.care.isConfirming = true
        productivity.care.pendingRequestID = requestID
        productivity.care.statusMessage = nil
        await sendControlMessage(.confirmCarePreview(requestID: requestID, previewID: previewID))
        return requestID
    }

    @discardableResult
    func cancelCarePreview(previewID: UUID) async -> UUID? {
        let activeID = productivity.care.cleanupPreview?.previewID ?? productivity.care.uninstallPreview?.previewID
        guard activeID == previewID, !productivity.care.isConfirming else {
            return nil
        }
        productivity.care.cleanupPreview = nil
        productivity.care.uninstallPreview = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        guard connectionState.isConnected else {
            return nil
        }
        let requestID = UUID()
        productivity.care.pendingRequestID = requestID
        await sendControlMessage(.cancelCarePreview(requestID: requestID, previewID: previewID))
        return requestID
    }

    func closeCareSheet() async {
        let pendingPreviewID = productivity.care.cleanupPreview?.previewID
            ?? productivity.care.uninstallPreview?.previewID
        productivity.care = ClientCareState()
        if let pendingPreviewID, connectionState.isConnected {
            await sendControlMessage(.cancelCarePreview(requestID: UUID(), previewID: pendingPreviewID))
        }
    }

    func clearCareStateForLockOrPolicy() {
        productivity.care = ClientCareState()
    }

    func handleIncomingCareAppList(_ list: CareAppList) {
        if let pending = productivity.care.pendingRequestID, pending != list.requestID {
            return
        }
        productivity.care.pendingRequestID = nil
        productivity.care.isLoading = false
        productivity.care.installedApps = list
    }

    func handleIncomingCarePreview(_ preview: CarePreviewPayload) {
        if let pending = productivity.care.pendingRequestID, pending != preview.requestID {
            return
        }
        productivity.care.pendingRequestID = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        switch preview {
        case let .cleanup(payload):
            productivity.care.cleanupPreview = payload
            productivity.care.uninstallPreview = nil
        case let .uninstall(payload):
            productivity.care.uninstallPreview = payload
            productivity.care.cleanupPreview = nil
        }
    }

    func handleIncomingCareActionResult(_ result: CareActionResult) {
        if productivity.care.pendingRequestID == result.requestID {
            productivity.care.pendingRequestID = nil
        }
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
