import CoreProtocol
import Foundation

struct ClientCleanupState {
    var isSheetOpen = false
    var openGroup: CleanupGroupKind?
    var model = CleanupModel()
    var requestID: UUID?
    var scanID: UUID?
    var confirmed: CleanupSelection?
    var isStopping = false
    var isCleanSent = false
}

extension WorkspaceStore {
    var cleanup: ClientCleanupState {
        productivity.cleanup
    }

    var isCleanupKnownToMac: Bool {
        negotiatedProtocolFeatures?.contains(.groupedCleanup) == true
    }

    func openFreeUpSpace() async {
        guard canControlHostCare else {
            return
        }
        productivity.cleanup.isSheetOpen = true
        productivity.cleanup.openGroup = nil
        guard isCleanupKnownToMac else {
            return
        }
        switch cleanup.model.phase {
        case .idle, .tooOld, .failed: await scanForCleanup()
        case .scanning, .ready, .cleaning, .finished: break
        }
    }

    func scanForCleanup() async {
        guard canControlHostCare, isCleanupKnownToMac, !failOnLockedMac() else {
            return
        }
        let id = UUID()
        productivity.cleanup.requestID = id
        productivity.cleanup.scanID = id
        productivity.cleanup.confirmed = nil
        productivity.cleanup.isStopping = false
        productivity.cleanup.openGroup = nil
        productivity.cleanup.model.startScan()
        await sendCleanup(.scan(requestID: id), for: id)
    }

    private func failOnLockedMac() -> Bool {
        guard isMacLocked else {
            return false
        }
        productivity.cleanupWatch?.cancel()
        productivity.cleanup.requestID = nil
        productivity.cleanup.confirmed = nil
        productivity.cleanup.openGroup = nil
        productivity.cleanup.model.fail(.macLocked)
        return true
    }

    func stopCleanup() async {
        guard let id = cleanup.requestID, !cleanup.isStopping else {
            return
        }
        productivity.cleanup.isStopping = true
        await sendCleanup(.stop(requestID: id), for: id)
    }

    func cleanUp(_ selection: CleanupSelection) async {
        guard canControlHostCare else {
            return
        }
        switch cleanup.model.phase {
        case .scanning:
            productivity.cleanup.confirmed = selection
            await stopCleanup()
        case let .ready(previewID):
            guard !failOnLockedMac() else {
                return
            }
            let id = UUID()
            productivity.cleanup.requestID = id
            productivity.cleanup.confirmed = nil
            productivity.cleanup.isStopping = false
            productivity.cleanup.isCleanSent = false
            productivity.cleanup.model.startCleaning()
            await sendCleanup(.clean(requestID: id, previewID: previewID, selection), for: id)
        case .idle, .tooOld, .cleaning, .finished, .failed:
            break
        }
    }

    func closeOpenCareSheet() async {
        switch activeCareSheet {
        case .freeUpSpace: await closeFreeUpSpace()
        case .removeApp: await closeCareSheet()
        case nil: break
        }
    }

    func updateMacForCleanup() async {
        await closeFreeUpSpace()
        await openHostUpdateSheet()
    }

    var offersSpaceForFile: Bool {
        canFreeUpSpace && fileTransferProgress.needsSpace
            && productivity.fileTransferMac?.publicKeyHex == activeConnectedHostPublicKeyHex
    }

    var offersSpaceForPhotos: Bool {
        canFreeUpSpace && productivity.photos.needsSpace && isMacOfPhotosConnected
    }

    private var canFreeUpSpace: Bool {
        canControlHostCare && isCleanupKnownToMac
    }

    func freeUpSpaceForFiles() async {
        guard offersSpaceForFile || offersSpaceForPhotos else {
            return
        }
        dismissFileTransferProgress()
        if productivity.photos.isSheetPresented {
            productivity.photos.leaveForCleaning()
        }
        await openFreeUpSpace()
    }

    func closeFreeUpSpace() async {
        productivity.cleanup.isSheetOpen = false
        productivity.photos.comeBackAfterCleaning()
        productivity.cleanup.openGroup = nil
        switch cleanup.model.phase {
        case .scanning where cleanup.confirmed != nil:
            break
        case .scanning:
            let id = cleanup.requestID
            clearCleanup()
            if let id, canControlHostCare {
                await sendControlMessage(.cleanup(.cancel(requestID: id)))
            }
        case .finished, .failed, .tooOld, .idle:
            clearCleanup()
        case .ready, .cleaning:
            break
        }
    }

    func hideCleanupForLock() {
        switch cleanup.model.phase {
        case .scanning where cleanup.confirmed != nil, .cleaning where !cleanup.isCleanSent:
            resetCleanup()
            productivity.cleanup.isSheetOpen = true
            productivity.cleanup.model.fail(.locked)
        case .failed(.locked):
            break
        case .cleaning, .finished:
            productivity.cleanup.isSheetOpen = false
            productivity.cleanup.openGroup = nil
            productivity.photos.comeBackAfterCleaning()
        case .idle, .scanning, .ready, .tooOld, .failed:
            forgetCleanup()
        }
    }

    private func clearCleanup() {
        var model = cleanup.model
        model.clear()
        forgetCleanup()
        productivity.cleanup.model = model
    }

    func forgetCleanup() {
        resetCleanup()
        productivity.photos.comeBackAfterCleaning()
    }

    private func resetCleanup() {
        productivity.cleanupWatch?.cancel()
        productivity.cleanupWatch = nil
        productivity.cleanup = ClientCleanupState()
    }

    func openCleanupGroup(_ kind: CleanupGroupKind?) {
        productivity.cleanup.openGroup = kind
    }

    func toggleCleanupGroup(_ kind: CleanupGroupKind) {
        if cleanup.confirmed == nil {
            productivity.cleanup.model.toggle(kind)
        }
    }

    func toggleCleanupItem(_ index: Int, in kind: CleanupGroupKind) {
        if cleanup.confirmed == nil {
            productivity.cleanup.model.toggle(index, in: kind)
        }
    }

    func handleIncomingCleanup(_ message: CleanupMessage) async {
        guard let id = cleanup.requestID else {
            return
        }
        switch message {
        case .scanEvent(id, let event):
            productivity.cleanup.model.receive(event)
            await finishCleanupScan(id)
        case .progress(id, let progress):
            productivity.cleanup.model.receive(progress)
            watchCleanup(id, for: productivityConfig.cleanupAnswerLimit) { $0.model.fail(.noAnswer) }
        case .result(id, let result):
            productivity.cleanupWatch?.cancel()
            productivity.cleanup.requestID = nil
            productivity.cleanup.model.finish(result)
        case .refused(id, let status):
            productivity.cleanupWatch?.cancel()
            productivity.cleanup.requestID = nil
            productivity.cleanup.model.fail(isMacLocked ? .macLocked : .refused(status))
        default:
            break
        }
    }

    private func finishCleanupScan(_ id: UUID) async {
        guard cleanup.model.previewID != nil else {
            watchCleanup(id, for: productivityConfig.cleanupAnswerLimit) { $0.model.fail(.noAnswer) }
            return
        }
        productivity.cleanup.isStopping = false
        watchCleanup(id, for: productivityConfig.cleanupLifetime) { $0.model.ageOut() }
        if let confirmed = cleanup.confirmed {
            await cleanUp(confirmed)
        }
    }

    private func sendCleanup(_ message: CleanupMessage, for id: UUID) async {
        watchCleanup(id, for: productivityConfig.cleanupAnswerLimit) { $0.model.fail(.noAnswer) }
        let didSend = await sendControlMessage(
            .cleanup(message),
            while: { [weak self] in self?.letsGo(of: message, for: id) == true }
        )
        if !didSend, cleanup.requestID == id {
            productivity.cleanupWatch?.cancel()
            productivity.cleanup.requestID = nil
            productivity.cleanup.model.fail(.notSent)
        }
    }

    private func letsGo(of message: CleanupMessage, for id: UUID) -> Bool {
        guard cleanup.requestID == id else {
            return false
        }
        if case .stop = message {
            return true
        }
        guard canControlHostCare else {
            return false
        }
        if case .clean = message {
            productivity.cleanup.isCleanSent = true
        }
        return true
    }

    private func watchCleanup(
        _ id: UUID,
        for limit: Duration,
        then change: @escaping @MainActor (inout ClientCleanupState) -> Void
    ) {
        productivity.cleanupWatch?.cancel()
        productivity.cleanupWatch = Task { @MainActor [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, !Task.isCancelled, self.cleanup.requestID == id else {
                return
            }
            change(&self.productivity.cleanup)
        }
    }
}
