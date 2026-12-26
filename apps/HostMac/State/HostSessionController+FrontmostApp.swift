import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func reconcileFrontmostAppObservation(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              productivity.clientActivity == .foreground,
              !surfaceState.isCaptureSuppressedByUserStop
        else {
            stopFrontmostAppObservation(forSession: sessionID)
            return
        }
        let alreadyObserving = productivity.frontmostAppSessionID == sessionID
        if !alreadyObserving {
            productivity.frontmostAppSessionID = sessionID
            productivity.hasSentFrontmostApp = false
            productivity.lastSentFrontmostBundleID = nil
            productivity.lastSentSimulatorState = nil
            frontmostAppObserver.startObserving { [weak self] rawBundleID in
                Task { @MainActor [weak self] in
                    await self?.publishFrontmostApp(rawBundleID, sessionID: sessionID, on: host)
                    await self?.followTextFocus(sessionID: sessionID, on: host)
                }
            }
        }
        await publishFrontmostApp(frontmostAppObserver.frontmostBundleID, sessionID: sessionID, on: host)
        await followTextFocus(sessionID: sessionID, on: host)
    }

    func stopFrontmostAppObservation(forSession sessionID: UUID?) {
        if let sessionID, let owner = productivity.frontmostAppSessionID, owner != sessionID {
            return
        }
        frontmostAppObserver.stopObserving()
        productivity.frontmostAppSessionID = nil
        productivity.hasSentFrontmostApp = false
        productivity.lastSentFrontmostBundleID = nil
        productivity.textFocus.stop()
    }

    private var canPermissionDependOnFrontApp: Bool {
        switch accessibilityPermission {
        case .someApps: true
        case .notAllowed: accessibilityChecker.asksPerApp && accessibilityChecker.isAccessibilityTrusted()
        case .unchecked, .allowed: false
        }
    }

    private func publishFrontmostApp(
        _ rawBundleID: String?,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              productivity.clientActivity == .foreground,
              productivity.frontmostAppSessionID == sessionID
        else {
            return
        }
        let parsedBundle: FrontmostAppBundleID? = rawBundleID.flatMap { try? FrontmostAppBundleID($0) }
        if !productivity.hasSentFrontmostApp || productivity.lastSentFrontmostBundleID != parsedBundle {
            productivity.hasSentFrontmostApp = true
            productivity.lastSentFrontmostBundleID = parsedBundle
            await sendControl(.frontmostApp(parsedBundle), sessionID: sessionID, on: host)
            if canPermissionDependOnFrontApp {
                await handleAccessibilityPermissionChanged()
            }
        }
        await publishSimulatorState(sessionID: sessionID, on: host)
    }

    private func publishSimulatorState(sessionID: UUID, on host: HostSessionArbiter) async {
        let state = inputEngine.simulatorInFront.state
        guard state != productivity.lastSentSimulatorState,
              await host.negotiatedFeatures(for: sessionID)?.contains(.simulatorFingers) == true,
              activeSessionID == sessionID
        else {
            return
        }
        productivity.lastSentSimulatorState = state
        sendNewest(.device(.simulatorState(state)), of: \.simulatorStates, sessionID: sessionID, on: host)
    }
}
