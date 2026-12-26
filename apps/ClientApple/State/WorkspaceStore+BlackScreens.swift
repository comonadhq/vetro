import CoreProtocol
import Foundation

struct ClientBlackScreens: Equatable, Sendable {
    struct Request: Equatable, Sendable {
        let id: UUID
        let isOn: Bool
    }

    var isOn = false
    var request: Request?
}

extension WorkspaceStore {
    var offersBlackScreens: Bool {
        negotiatedProtocolFeatures?.contains(.blackScreens) == true
    }

    var areMacScreensBlack: Bool {
        deviceDisplay.blackScreens.isOn
    }

    var isBlackScreensOn: Bool {
        deviceDisplay.blackScreens.request?.isOn ?? areMacScreensBlack
    }

    func setBlackScreens(isOn: Bool) async {
        guard offersBlackScreens, deviceDisplay.blackScreens.request == nil,
              !isOn || block(of: .blackScreens) == nil
        else {
            return
        }
        let request = ClientBlackScreens.Request(id: UUID(), isOn: isOn)
        deviceDisplay.blackScreens.request = request
        displayFocusState.surfaceNoticeBanner = nil
        let didSend = await sendControlMessageChecked(
            .blackScreens(.set(requestID: request.id, isOn: isOn))
        )
        guard didSend else {
            endWait(for: request)
            return
        }
        Task { [weak self, surfaceRequestTimeout] in
            try? await Task.sleep(for: surfaceRequestTimeout)
            self?.endWait(for: request)
        }
    }

    func showPictureOfTheMacAgain() async {
        await setBlackScreens(isOn: false)
    }

    func handleIncomingBlackScreens(_ message: BlackScreensMessage) {
        switch message {
        case let .state(isOn):
            let previous = deviceDisplay.blackScreens
            deviceDisplay.blackScreens = ClientBlackScreens(isOn: isOn)
            if previous.isOn, !isOn, previous.request == nil {
                displayFocusState.surfaceNoticeBanner = """
                The screens of this Mac show the picture again. Turn on Black Screens in Windows to hide it.
                """
            }
        case let .refused(requestID, reason):
            if deviceDisplay.blackScreens.request?.id == requestID {
                deviceDisplay.blackScreens.request = nil
            }
            displayFocusState.surfaceNoticeBanner = reason.text
        case .set:
            break
        }
    }

    private func endWait(for request: ClientBlackScreens.Request) {
        guard deviceDisplay.blackScreens.request == request else {
            return
        }
        deviceDisplay.blackScreens.request = nil
        displayFocusState.surfaceNoticeBanner = "The Mac did not get the request. Try again."
    }
}

extension BlackScreensRefusal {
    var text: LocalizedStringResource {
        switch self {
        case .noControl:
            ControlRefusal.text
        case .sharingStopped:
            LocalizedStringResource(stringLiteral: FunctionBlock.macRefuses(.sharingStopped).text)
        case .noScreen:
            "This Mac has no screen of its own now. Connect a display to it first."
        case .screensStillShow:
            "The screens of this Mac still show the picture. Try Black Screens again in Windows."
        }
    }
}
