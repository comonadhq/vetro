import Foundation

extension WorkspaceStore {
    var dictationLanguages: DictationLanguages {
        productivity.dictationLanguages
    }

    var dictationLocale: Locale {
        dictationLanguages.active.map(Locale.init(identifier:)) ?? productivityConfig.dictationLocale
    }

    var dictationBanner: ClientDictationBanner? {
        guard dictationState.isActive || hasDictationFailed else {
            return productivity.dictationDownload?.banner
        }
        if dictationState == .listening(volatileText: ""), dictationLanguages.next != nil,
           let active = dictationLanguages.active {
            return .localized("Listening in \(DictationLanguages.title(of: active))…")
        }
        return dictationState.banner
    }

    var hasDictationFailed: Bool {
        guard case let .failed(error) = dictationState else {
            return false
        }
        return error != .ended(.passwordField) || textFocus?.isPassword == true
    }

    private var dictationEnd: DictationCancellationReason? {
        if case let .failed(.ended(reason)) = dictationState { reason } else { nil }
    }

    var isDictationNews: Bool {
        dictationEnd?.isNews == true
    }

    var canGoOnDictating: Bool {
        if case .ready = productivity.dictationDownload, !dictationState.isActive, !hasDictationFailed {
            return true
        }
        return dictationEnd?.asksForATap == true
    }

    var isMicrophoneRefused: Bool {
        dictationState == .failed(.permissionDenied)
    }

    var isDictationBannerRunning: Bool {
        dictationState.isActive || (isDownloadRunning && !hasDictationFailed)
    }

    func stopDictationBanner() async {
        if dictationState.isActive {
            await stopDictation()
        } else {
            stopDictationDownload()
        }
    }

    func switchDictationLanguage() {
        guard currentDictationPolicy.canDictate else {
            showInputBlockNotice()
            return
        }
        guard dictationLanguages.next != nil else {
            return
        }
        setDictationLanguages(dictationLanguages.switched)
        guard dictationState.isActive, dictationState != .finalizing, productivity.dictationRestart == nil else {
            return
        }
        if productivity.activeDictationSession == nil {
            cancelOpenDictation(reason: .userStopped)
        }
        productivity.dictationRestart = Task { @MainActor [weak self] in
            await Task { await self?.finishDictation() }.value
            guard let self, !Task.isCancelled else {
                return
            }
            productivity.dictationRestart = nil
            productivity.dictationJoinsNextText = true
            await startDictation()
        }
    }

    func joinedAfterSwitch(_ text: String, in language: String) -> String {
        guard productivity.dictationJoinsNextText, !text.isEmpty else {
            return text
        }
        productivity.dictationJoinsNextText = false
        return DictationLanguages.spaced(text, after: productivity.lastDictatedCharacter, in: language)
    }

    func setDictationLanguages(_ languages: DictationLanguages) {
        productivity.dictationLanguages = languages
        languages.save(to: productivityConfig.toolbarDefaults)
    }

    func loadDictationCatalog() async {
        productivity.dictationCatalog = await dictationBackend.catalog()
    }

    func chooseDictationLanguage(_ name: String) {
        guard let catalog = productivity.dictationCatalog else {
            return
        }
        let chosen = catalog.chosen(from: dictationLanguages)
        let needsFiles = !catalog.installed.contains(name)
        if case .running(name, _) = productivity.dictationDownload {
            return
        }
        if needsFiles, chosen.names == [name] || productivity.dictationDownload == .failed(name) {
            askForDictationFiles(name)
        } else if chosen.names.contains(name) {
            setDictationLanguages(chosen.removing(name))
        } else if !hasPlaceForDictationLanguage {
            return
        } else if needsFiles {
            askForDictationFiles(name)
        } else {
            setDictationLanguages(chosen.adding(name))
        }
    }

    func askForDictationFiles(_ name: String) {
        if !isDownloadRunning {
            productivity.dictationDownload = .asking(name)
        }
    }

    var hasPlaceForDictationLanguage: Bool {
        let names = (productivity.dictationCatalog?.chosen(from: dictationLanguages) ?? dictationLanguages).names
        if case let .running(name, _) = productivity.dictationDownload, !names.contains(name) {
            return names.count + 1 < DictationLanguages.most
        }
        return names.count < DictationLanguages.most
    }

    var isDictationQuestionOpen: Bool {
        if case .asking = productivity.dictationDownload { true } else { false }
    }

    private var isDownloadRunning: Bool {
        if case .running = productivity.dictationDownload { true } else { false }
    }

    func dismissDictationDownload() {
        if !isDownloadRunning {
            productivity.dictationDownload = nil
        }
    }

    func downloadDictationLanguage(_ name: String) {
        guard !isDownloadRunning else {
            return
        }
        if hasDictationFailed {
            productivity.dictationState = .idle
        }
        let id = UUID()
        let stopped = productivity.dictationDownloadTask
        productivity.dictationDownloadID = id
        productivity.dictationDownload = .running(name, percent: 0)
        productivity.dictationDownloadTask = Task { @MainActor [weak self] in
            await stopped?.value
            await self?.runDictationDownload(name, id: id)
        }
    }

    private func runDictationDownload(_ name: String, id: UUID) async {
        let chosen = await dictationBackend.catalog().chosen(from: dictationLanguages)
        guard productivity.dictationDownloadID == id else {
            return
        }
        var isReady = true
        do throws(DictationBackendError) {
            try await dictationBackend.download(name, keeping: chosen) { [weak self] percent in
                if self?.productivity.dictationDownloadID == id {
                    self?.productivity.dictationDownload = .running(name, percent: percent)
                }
            }
        } catch {
            isReady = false
        }
        let catalog = await dictationBackend.catalog()
        if !isReady || productivity.dictationDownloadID != id {
            await dictationBackend.release(name)
        }
        guard productivity.dictationDownloadID == id else {
            return
        }
        productivity.dictationDownloadID = nil
        productivity.dictationDownloadTask = nil
        productivity.dictationCatalog = catalog
        if isReady {
            addLoadedLanguage(name, to: catalog.chosen(from: dictationLanguages))
            let active = catalog.chosen(from: dictationLanguages).active
            productivity.dictationDownload = active == name ? .ready(name) : nil
        } else {
            productivity.dictationDownload = .failed(name)
        }
    }

    var spokenDownloadEnd: LocalizedStringResource? {
        guard !faceIDLockController.shouldBlockVideoFrames, !isDictationInUse, !hasDictationFailed else {
            return nil
        }
        let download = productivity.dictationDownload
        return productivity.isDictationSheetOpen ? download?.readySentence ?? download?.endSentence : download?
            .endSentence
    }

    private func addLoadedLanguage(_ name: String, to chosen: DictationLanguages) {
        guard !chosen.names.contains(name) else {
            return
        }
        let isInUse = isDictationInUse
        setDictationLanguages(isInUse ? DictationLanguages(chosen.names + [name]) : chosen.adding(name))
    }

    func stopDictationDownload() {
        guard case .running = productivity.dictationDownload else {
            return
        }
        productivity.dictationDownloadID = nil
        productivity.dictationDownloadTask?.cancel()
        productivity.dictationDownload = nil
    }
}
