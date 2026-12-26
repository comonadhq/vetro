import CoreProtocol
import Foundation

struct ClientPhotoRun {
    let number: Int
    let session: UUID
    let folder: URL
}

extension WorkspaceStore {
    private static let loadReportPause = Duration.milliseconds(200)

    var photoFolder: URL {
        productivity.transferFolder.appending(path: "photos", directoryHint: .isDirectory)
    }

    private var canSendPhotos: Bool {
        !productivity.photos.isRunning && !productivity.fileTransferProgress.isActive
            && !productivity.isClipboardImageOnItsWay
    }

    var canTryPhotosAgain: Bool {
        isEffectiveInputEnabled && canSendPhotos && productivity.photos.canTryAgain && isMacOfPhotosConnected
    }

    var isMacOfPhotosConnected: Bool {
        productivity.photos.macKey == activeConnectedHostPublicKeyHex
    }

    var showsPhotoPages: Bool {
        !faceIDLockController.shouldBlockVideoFrames && !isAnswerPanelOpen
    }

    func openPhotoPicker() {
        guard isEffectiveInputEnabled, canSendPhotos else {
            return
        }
        productivity.photos.isPickerPresented = true
    }

    func closePhotos() {
        productivity.photos.isPickerPresented = false
        productivity.photos.isSheetPresented = false
        productivity.photos.clear()
        if productivity.photos.rows.isEmpty {
            productivity.photoItems = [:]
        }
    }

    func sendPhotos(_ items: [any ClientPhotoItem]) async {
        productivity.photos.isPickerPresented = false
        guard !items.isEmpty, canSendPhotos else {
            return
        }
        let rows = productivity.photos.start(
            items.map { $0.name ?? String(localized: "Photo") },
            for: activeConnectedHostPublicKeyHex
        )
        productivity.photoItems = Dictionary(uniqueKeysWithValues: zip(rows, items))
        await sendPhotoRows(rows)
    }

    func tryPhotosAgain() async {
        guard canTryPhotosAgain else {
            return
        }
        await sendPhotoRows(productivity.photos.tryAgain())
    }

    var photoRun: ClientPhotoRun {
        ClientPhotoRun(
            number: productivity.photos.run,
            session: activeSessionToken,
            folder: photoFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        )
    }

    private func isCurrent(_ run: ClientPhotoRun) -> Bool {
        activeSessionToken == run.session && productivity.photos.run == run.number
    }

    private func sendPhotoRows(_ rows: [ClientPhotoQueue.Row.ID]) async {
        let run = photoRun
        let earlier = productivity.photoWork
        productivity.fileTransferMac = macOfSession
        let work = Task {
            await earlier?.value
            await sendPhotoRows(rows, in: run)
        }
        productivity.photoWork = work
        await work.value
    }

    private func sendPhotoRows(_ rows: [ClientPhotoQueue.Row.ID], in run: ClientPhotoRun) async {
        try? FileManager.default.removeItem(at: photoFolder)
        for row in rows where productivity.photos.isOpen(row) {
            guard let item = productivity.photoItems[row] else {
                productivity.photos.change(row, to: .notLoaded)
                continue
            }
            if let failure = photoBlock(token: run.session) {
                productivity.photos.endAll(as: failure)
                break
            }
            await sendPhoto(item, as: row, in: run)
            try? FileManager.default.removeItem(at: run.folder)
            guard productivity.photos.run == run.number else {
                return
            }
            if case let .failed(failure) = productivity.photos.state(of: row), failure.endsTheQueue {
                productivity.photos.endAll(as: failure)
            }
        }
        guard isCurrent(run), rows.contains(where: { productivity.photos.state(of: $0) != nil }) else {
            return
        }
        releasePhotoProgress()
        if productivity.photos.hasOpenProblem {
            productivity.photos.isSheetPresented = true
        }
    }

    func cancelTransfer() async {
        if productivity.photos.isRunning {
            await cancelPhotos()
        } else {
            await cancelActiveFileTransfer()
        }
    }

    func cancelPhotos() async {
        guard productivity.photos.isRunning else {
            return
        }
        let token = activeSessionToken
        productivity.photoLoad?.cancel()
        productivity.photos.cancel()
        await cancelActiveFileTransfer()
        if activeSessionToken == token, !productivity.photos.isRunning {
            releasePhotoProgress()
        }
    }

    private func releasePhotoProgress() {
        if productivity.photos.releaseProgress() {
            productivity.fileTransferProgress = .idle
        }
    }

    func endPhotosWithSession() {
        let wasRunning = productivity.photos.isRunning
        productivity.photoLoad?.cancel()
        productivity.photos.endAll(as: .disconnected)
        productivity.photos.isPickerPresented = false
        if wasRunning, productivity.photos.hasOpenProblem {
            productivity.photos.isSheetPresented = true
        }
    }

    private func photoBlock(token: UUID) -> FileTransferFailure? {
        guard connectionState.isConnected, activeSessionToken == token, activeTransport != nil else {
            return .disconnected
        }
        return isInputPermitted ? isMacLocked ? .screenLocked : nil : .viewOnly
    }

    private func sendPhoto(
        _ item: any ClientPhotoItem,
        as row: ClientPhotoQueue.Row.ID,
        in run: ClientPhotoRun
    ) async {
        guard let type = PhotoFiles.bestType(of: item.types),
              let loaded = await loadPhoto(item, type: type, as: row, in: run),
              let files = try? PhotoFiles.contents(of: loaded, suggested: item.name), !files.isEmpty
        else {
            if productivity.photos.run == run.number {
                productivity.photos.change(row, to: .notLoaded)
            }
            return
        }
        guard productivity.photos.run == run.number else {
            return
        }
        productivity.photos.rename(row, to: files[0].lastPathComponent)
        for (file, part) in zip(files, PhotoFiles.parts(of: files))
            where productivity.photos.isOpen(row) && !productivity.photos.isCancelled {
            guard photoBlock(token: run.session) == nil, let transport = activeTransport else {
                productivity.photos.change(row, to: .failed(photoBlock(token: run.session) ?? .disconnected))
                return
            }
            await sendBulkFile(at: file, session: run.session, transport: transport) { [weak self] progress in
                await self?.showPhoto(progress, of: part, as: row, in: run)
            }
            guard productivity.photos.run == run.number else {
                return
            }
        }
    }

    func showPhoto(
        _ progress: ClientFileTransferProgress,
        of part: ClientPhotoPart,
        as row: ClientPhotoQueue.Row.ID,
        in run: ClientPhotoRun
    ) async {
        guard activeSessionToken == run.session else {
            return
        }
        guard isCurrent(run), productivity.photos.isOpen(row) else {
            if progress.canCancel {
                await cancelFileSender()
            }
            return
        }
        productivity.fileTransferProgress = progress
        productivity.photos.change(row, to: progress.photoState(of: part))
    }

    private func loadPhoto(
        _ item: any ClientPhotoItem,
        type: String,
        as row: ClientPhotoQueue.Row.ID,
        in run: ClientPhotoRun
    ) async -> URL? {
        let load = FileLoad()
        let name = item.name ?? String(localized: "Photo")
        productivity.photoLoad = load
        let report = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.isCurrent(run), self.productivity.photos.isOpen(row) {
                self.productivity.fileTransferProgress = .loading(fileName: name, fraction: load.fraction)
                self.productivity.photos.change(row, to: .loading(load.fraction))
                try? await Task.sleep(for: Self.loadReportPause)
            }
        }
        defer {
            report.cancel()
            if productivity.photoLoad === load {
                productivity.photoLoad = nil
            }
        }
        let copy = Task {
            defer {
                if load.isCancelled {
                    try? FileManager.default.removeItem(at: run.folder)
                }
            }
            return try await item.copyFile(ofType: type, into: run.folder, load: load)
        }
        return await load.result(of: copy)
    }
}

private extension FileTransferFailure {
    var endsTheQueue: Bool {
        switch self {
        case .cancelledByClient, .viewOnly, .disconnected, .creditTimeout, .screenLocked: true
        case .tooLarge, .integrity, .storage, .protocolViolation, .busy: false
        }
    }
}
