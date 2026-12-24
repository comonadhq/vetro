import CoreProtocol
import Foundation

extension WorkspaceStore {
    private static let loadReportPause = Duration.milliseconds(200)

    var photoFolder: URL {
        productivity.transferFolder.appending(path: "photos", directoryHint: .isDirectory)
    }

    private var canSendPhotos: Bool {
        !productivity.photos.isRunning && !productivity.fileTransferProgress.isActive
            && !productivity.isClipboardImageOnItsWay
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
    }

    func sendPhotos(_ items: [any ClientPhotoItem]) async {
        productivity.photos.isPickerPresented = false
        guard !items.isEmpty, canSendPhotos else {
            return
        }
        productivity.fileTransferMac = macOfSession
        let token = activeSessionToken
        let folder = photoFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: photoFolder)
        let rows = productivity.photos.start(items.map { $0.name ?? String(localized: "Photo") })
        for (item, row) in zip(items, rows) where productivity.photos.isOpen(row) {
            if let failure = photoBlock(token: token) {
                productivity.photos.endAll(as: failure)
                break
            }
            await sendPhoto(item, as: row, session: token, folder: folder)
            try? FileManager.default.removeItem(at: folder)
            if case let .failed(failure) = productivity.photos.state(of: row), failure.endsTheQueue {
                productivity.photos.endAll(as: failure)
            }
        }
        guard activeSessionToken == token, rows.contains(where: { productivity.photos.state(of: $0) != nil }) else {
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
        return isInputPermitted ? nil : .viewOnly
    }

    private func sendPhoto(
        _ item: any ClientPhotoItem,
        as row: ClientPhotoQueue.Row.ID,
        session token: UUID,
        folder: URL
    ) async {
        guard let type = PhotoFiles.bestType(of: item.types),
              let loaded = await loadPhoto(item, type: type, as: row, folder: folder),
              let files = try? PhotoFiles.contents(of: loaded, suggested: item.name), !files.isEmpty
        else {
            productivity.photos.change(row, to: .notLoaded)
            return
        }
        productivity.photos.rename(row, to: files[0].lastPathComponent)
        for (part, file) in files.enumerated()
            where productivity.photos.isOpen(row) && !productivity.photos.isCancelled {
            guard photoBlock(token: token) == nil, let transport = activeTransport else {
                productivity.photos.change(row, to: .failed(photoBlock(token: token) ?? .disconnected))
                return
            }
            await sendBulkFile(at: file, session: token, transport: transport) { [weak self] progress in
                await self?.showPhoto(progress, part: part, of: files.count, as: row, session: token)
            }
        }
    }

    func showPhoto(
        _ progress: ClientFileTransferProgress,
        part: Int,
        of parts: Int,
        as row: ClientPhotoQueue.Row.ID,
        session token: UUID
    ) async {
        guard activeSessionToken == token else {
            return
        }
        guard productivity.photos.isOpen(row) else {
            if progress.canCancel {
                await cancelFileSender()
            }
            return
        }
        productivity.fileTransferProgress = progress
        productivity.photos.change(row, to: progress.photoState(part: part, of: parts))
    }

    private func loadPhoto(
        _ item: any ClientPhotoItem,
        type: String,
        as row: ClientPhotoQueue.Row.ID,
        folder: URL
    ) async -> URL? {
        let load = FileLoad()
        let name = item.name ?? String(localized: "Photo")
        productivity.photoLoad = load
        let report = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.productivity.photos.isOpen(row) {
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
        return try? await item.copyFile(ofType: type, into: folder, load: load)
    }
}

private extension FileTransferFailure {
    var endsTheQueue: Bool {
        switch self {
        case .cancelledByClient, .viewOnly, .disconnected, .creditTimeout: true
        case .tooLarge, .integrity, .storage, .protocolViolation, .busy: false
        }
    }
}
