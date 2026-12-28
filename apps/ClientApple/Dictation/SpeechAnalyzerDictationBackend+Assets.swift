import Foundation
import Speech

extension SpeechAnalyzerDictationBackend {
    func catalog() async -> DictationCatalog {
        let supported = await DictationTranscriber.supportedLocales
        let installed = await DictationTranscriber.installedLocales
        let phoneLanguage = await DictationTranscriber.supportedLocale(equivalentTo: .current)
        return DictationCatalog(
            supported: supported.map { $0.identifier(.bcp47) },
            installed: Set(installed.map { $0.identifier(.bcp47) }),
            phoneLanguage: phoneLanguage?.identifier(.bcp47)
        )
    }

    func requireInstalled(
        _ transcriber: DictationTranscriber,
        locale: Locale
    ) async throws(DictationBackendError) {
        try await checkInstallation(transcriber, locale: locale)
        if await !AssetInventory.reservedLocales.contains(locale) {
            _ = try? await AssetInventory.reserve(locale: locale)
        }
    }

    func checkInstallation(
        _ transcriber: DictationTranscriber,
        locale: Locale
    ) async throws(DictationBackendError) {
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed: return
        case .supported, .downloading:
            throw .needsDownload(locale.identifier(.bcp47))
        case .unsupported:
            throw .onDeviceAssetUnavailable
        @unknown default:
            throw .onDeviceAssetUnavailable
        }
    }

    func download(
        _ name: String,
        keeping chosen: DictationLanguages,
        onProgress: @escaping @MainActor @Sendable (Int) -> Void
    ) async throws(DictationBackendError) {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: name)) else {
            throw .unsupportedLocale
        }
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
        do {
            if let request = try await installationRequest(for: transcriber, locale: locale, keeping: chosen) {
                try await install(request, onProgress: onProgress)
            }
        } catch {
            throw Task.isCancelled ? .cancelled : .onDeviceAssetUnavailable
        }
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw .onDeviceAssetUnavailable
        }
    }

    func release(_ name: String) async {
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: name)) {
            await AssetInventory.release(reservedLocale: locale)
        }
    }

    private func install(
        _ request: AssetInstallationRequest,
        onProgress: @escaping @MainActor @Sendable (Int) -> Void
    ) async throws {
        let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { progress, _ in
            let percent = Int((min(max(progress.fractionCompleted, 0), 1) * 100).rounded(.down))
            Task { @MainActor in onProgress(percent) }
        }
        defer { observation.invalidate() }
        try await withTaskCancellationHandler {
            try await request.downloadAndInstall()
        } onCancel: {
            request.progress.cancel()
        }
    }

    private func installationRequest(
        for transcriber: DictationTranscriber,
        locale: Locale,
        keeping chosen: DictationLanguages
    ) async throws -> AssetInstallationRequest? {
        let reserved = await AssetInventory.reservedLocales
        if reserved.count >= AssetInventory.maximumReservedLocales {
            let unused = chosen.unused(in: reserved.map { $0.identifier(.bcp47) }, for: locale.identifier(.bcp47))
            for other in reserved where unused.contains(other.identifier(.bcp47)) {
                await AssetInventory.release(reservedLocale: other)
            }
        }
        return try await AssetInventory.assetInstallationRequest(supporting: [transcriber])
    }
}
