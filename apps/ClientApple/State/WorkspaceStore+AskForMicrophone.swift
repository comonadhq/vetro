import Foundation

struct AskingDictationInput: DictationInput {
    let store: WorkspaceStore
    let backend: any OnDeviceDictationBackend

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        await store.askForMicrophone(with: backend) { $0.isSceneActive }
    }

    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        try await backend.startSession(locale: locale, isStillAuthorized: isStillAuthorized)
    }
}

extension WorkspaceStore {
    private static let longestReturn = Duration.seconds(2)

    var isMicrophoneQuestionOpen: Bool {
        productivity.isMicrophoneQuestionOpen && faceIDLockController.sceneState != .background
    }

    var isAskingForMicrophone: Bool {
        productivity.isAskingForMicrophone && faceIDLockController.sceneState != .background
    }

    var isActiveOrAsking: Bool {
        isSceneActive || isAskingForMicrophone
    }

    func askForMicrophone(
        with backend: any OnDeviceDictationBackend,
        thenWaitUntil isReady: @MainActor (WorkspaceStore) -> Bool
    ) async -> DictationPermissionStatus {
        guard backend.isMicrophoneUndecided else {
            return await backend.requestMicrophonePermission()
        }
        guard !productivity.isAskingForMicrophone else {
            return .left
        }
        productivity.isAskingForMicrophone = true
        defer { productivity.isAskingForMicrophone = false }
        productivity.isMicrophoneQuestionOpen = true
        let answer = await backend.requestMicrophonePermission()
        productivity.isMicrophoneQuestionOpen = false
        let end = ContinuousClock.now + Self.longestReturn
        while !isReady(self), isAskingForMicrophone, !Task.isCancelled, end > .now {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return isReady(self) ? answer : .left
    }
}
