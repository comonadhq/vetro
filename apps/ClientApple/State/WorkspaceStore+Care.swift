import CoreProtocol
import Foundation

enum ClientCareSheet: Equatable, Identifiable, Sendable {
    case freeUpSpace
    case removeApp

    var id: Self {
        self
    }
}

enum PendingCareRequest: Equatable, Sendable {
    case listApps(requestID: UUID)
    case uninstallPreview(requestID: UUID)
    case uninstallConfirm(requestID: UUID, previewID: UUID)
    case cancel(requestID: UUID, previewID: UUID)

    func matchesResult(_ result: CareActionResult) -> Bool {
        switch self {
        case let .listApps(requestID):
            result.requestID == requestID && result.action == .listApps
        case let .uninstallPreview(requestID):
            result.requestID == requestID && result.action == .uninstallPreview
        case let .uninstallConfirm(requestID, previewID):
            result.requestID == requestID && result.action == .uninstallConfirm && result.previewID == previewID
        case let .cancel(requestID, previewID):
            result.requestID == requestID && result.action == .uninstallCancel && result.previewID == previewID
        }
    }
}

struct ClientCareState: Equatable, Sendable {
    var isSheetOpen = false
    var isLoading = false
    var isConfirming = false
    var pendingRequest: PendingCareRequest?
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

    static func keptAppLabel(_ reason: CareDenialReason) -> LocalizedStringResource {
        switch reason {
        case .permissionDenied:
            "macOS wants an administrator password for this app, so move it to the Trash on the Mac."
        default:
            denialReasonLabel(reason)
        }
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
             .inUse, .inCloud, .interrupted, .holdsPrograms:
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
        case .permissionDenied:
            "The Mac refused this. On the Mac, open Vetro, Settings, Permissions and allow App Management."
        case .walkTimedOut: "The Mac needed too much time. Try again."
        case .disappeared, .notAppBundle, .outsideAllowlist: "This app is not on the Mac now. Refresh the list."
        default: "The Mac cannot remove this app. Remove it on the Mac."
        }
    }

    private static func doneMessage(for result: CareActionResult) -> LocalizedStringResource {
        switch result.action {
        case .uninstallConfirm:
            "The app is in the Trash of the Mac."
        case .listApps, .cleanupPreview, .cleanupConfirm, .cleanupCancel, .uninstallPreview, .uninstallCancel:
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
        case .inUse: "In use now"
        case .inCloud: "Stored in the cloud"
        case .interrupted: "Stopped in time"
        case .holdsPrograms: "Contains programs"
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
        if productivity.cleanup.isSheetOpen {
            return .freeUpSpace
        }
        return productivity.care.isSheetOpen ? .removeApp : nil
    }

    var careState: ClientCareState {
        productivity.care
    }

    @discardableResult
    func openRemoveAppSheet() async -> UUID? {
        guard canControlHostCare else {
            return nil
        }
        advanceCareGeneration()
        productivity.care = ClientCareState(isSheetOpen: true)
        return await requestCareAppList()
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
            .confirmCarePreview(requestID: requestID, previewID: previewID),
            generation: generation
        ) else {
            resolveFailedCareSend(expectedPending: pending)
            return nil
        }
        return requestID
    }

    @discardableResult
    func cancelCarePreview(previewID: UUID) async -> UUID? {
        guard canControlHostCare,
              productivity.care.uninstallPreview?.previewID == previewID,
              !productivity.care.isConfirming
        else {
            return nil
        }
        let generation = productivity.careGeneration
        productivity.care.uninstallPreview = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        let requestID = UUID()
        let pending = PendingCareRequest.cancel(requestID: requestID, previewID: previewID)
        productivity.care.pendingRequest = pending
        guard await sendCareControlMessageChecked(
            .cancelCarePreview(requestID: requestID, previewID: previewID),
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
            guard !productivity.care.isConfirming,
                  productivity.care.uninstallPreview?.previewID == expectedPreviewID
            else {
                return false
            }
        } else if productivity.care == ClientCareState() {
            return false
        }
        let cancelledID = pendingCancelID
        advanceCareGeneration()
        let cancelGeneration = productivity.careGeneration
        productivity.care = ClientCareState()
        guard canControlHostCare, let cancelledID else {
            return true
        }
        _ = await sendCareControlMessageChecked(
            .cancelCarePreview(requestID: UUID(), previewID: cancelledID),
            generation: cancelGeneration
        )
        return true
    }

    private var pendingCancelID: UUID? {
        if let previewID = productivity.care.uninstallPreview?.previewID {
            return previewID
        }
        if case let .cancel(_, previewID) = productivity.care.pendingRequest {
            return previewID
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
        if productivity.care.isSheetOpen {
            productivity.care.statusMessage = "The Mac did not get the request. Try again."
        }
    }

    func handleIncomingCareAppList(_ list: CareAppList) {
        guard canControlHostCare,
              productivity.care.isSheetOpen,
              productivity.care.pendingRequest == .listApps(requestID: list.requestID)
        else {
            return
        }
        productivity.care.pendingRequest = nil
        productivity.care.isLoading = false
        productivity.care.installedApps = list
    }

    func handleIncomingCarePreview(_ preview: UninstallPreviewPayload) {
        guard canControlHostCare,
              productivity.care.isSheetOpen,
              productivity.care.pendingRequest == .uninstallPreview(requestID: preview.requestID)
        else {
            return
        }
        productivity.care.pendingRequest = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        productivity.care.lastResult = nil
        productivity.care.statusMessage = nil
        productivity.care.uninstallPreview = preview
    }

    func handleIncomingCareActionResult(_ result: CareActionResult) {
        guard canControlHostCare,
              productivity.care.isSheetOpen,
              productivity.care.pendingRequest?.matchesResult(result) == true
        else {
            return
        }
        productivity.care.pendingRequest = nil
        productivity.care.isLoading = false
        productivity.care.isConfirming = false
        productivity.care.lastResult = result
        productivity.care.statusMessage = result.status == .refusedNotReady && isMacLocked
            ? "The Mac is locked, so the app stays on the Mac. Unlock it, then try again."
            : ClientCareCopy.statusMessage(for: result)

        guard result.action == .uninstallConfirm,
              let removedPath = productivity.care.uninstallPreview?.bundlePath,
              result.previewID == productivity.care.uninstallPreview?.previewID
        else {
            return
        }
        productivity.care.uninstallPreview = nil
        if result.status == .done, let existing = productivity.care.installedApps {
            productivity.care.installedApps = try? CareAppList(
                requestID: existing.requestID,
                apps: existing.apps.filter { $0.bundlePath != removedPath },
                omittedAppCount: existing.omittedAppCount,
                didHitTimeLimit: existing.didHitTimeLimit
            )
        }
    }

    func applyCareControl(_ message: ControlMessage) async -> Bool {
        switch message {
        case let .careAppList(appList):
            handleIncomingCareAppList(appList)
        case let .carePreview(preview):
            handleIncomingCarePreview(preview)
        case let .careActionResult(result):
            handleIncomingCareActionResult(result)
        case let .cleanup(message):
            await handleIncomingCleanup(message)
        case let .openApps(message):
            handleIncomingOpenApps(message)
        default:
            return false
        }
        return true
    }
}
