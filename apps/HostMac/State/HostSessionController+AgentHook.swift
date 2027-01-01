import AgentHook
import CoreProtocol
import Foundation

extension HostSessionController {
    var isAgentPaused: Bool {
        agentHook.pause.isActive(at: approvalDesk.monotonicNow())
    }

    func previewAgentHook(in file: URL? = nil) {
        agentHook.problem = nil
        guard agentHook.services.isInstalled else {
            agentHook.problem = .appNotInstalled
            return
        }
        do {
            agentHook.change = try agentHook.services.files.turningOn(in: file ?? agentHook.services.usualFile)
        } catch {
            agentHook.problem = error
        }
    }

    func leaveAgentHookSetup() {
        agentHook.change = nil
        agentHook.problem = nil
    }

    func turnOnAgentHook(_ change: AgentHookChange, alertsPhone: Bool? = nil) {
        leaveAgentHookSetup()
        do {
            try agentHook.services.files.write(change)
        } catch {
            agentHook.problem = error
            return
        }
        agentHook.services.settings.save(change.file)
        startAgentHookIfOn()
        if let alertsPhone, alertsPhone != alerts.isOn {
            turnAlerts(alertsPhone)
        }
    }

    func turnOffAgentHook() {
        stopAgentHook()
        agentHook.problem = nil
        agentHook.pause = AgentHookPause()
        let settings = agentHook.services.settings
        guard let file = settings.file else {
            return
        }
        do {
            if let change = try agentHook.services.files.turningOff(in: file) {
                try agentHook.services.files.write(change)
            }
            settings.save(nil)
        } catch {
            settings.save(file, isEntryLeft: true)
            agentHook.problem = .entryLeft
        }
    }

    func stopAgentHook() {
        agentHook.server?.stop()
        agentHook.server = nil
    }

    func startAgentHookIfOn() {
        guard case let .doesNotAnswer(file) = agentHook.status else {
            return
        }
        agentHook.problem = nil
        guard agentHook.services.files.isOn(in: file) else {
            agentHook.problem = .entryMissing
            return
        }
        let server = AgentHookServer(path: agentHook.services.socketPath) { [weak self] request, reply in
            await self?.answerAgent(request) { reply.send($0) }
        }
        if server.start() {
            agentHook.server = server
        } else {
            agentHook.problem = .socketNotOpen
        }
    }

    func endAgentPause() {
        agentHook.pause = AgentHookPause()
    }

    func answerAgent(_ request: AgentHookRequest, reply: @escaping @Sendable (AgentHookAnswer) -> Bool) async {
        guard case .answers = agentHook.status, !isAgentPaused,
              let command = try? AgentCommand(folder: request.folder, command: request.command)
        else {
            _ = reply(.noDecision)
            return
        }
        let outcome = await askPhoneAnywhere(.agentCommand(command)) { _ in reply(.allow) ? .done : .withdrawn }
        switch outcome {
        case .ended(.done):
            agentHook.pause.note(isRefusal: false, at: approvalDesk.monotonicNow())
        case .ended(.denied):
            _ = reply(.denied)
            agentHook.pause.note(isRefusal: true, at: approvalDesk.monotonicNow())
        case .ended(.expired):
            _ = reply(.notApproved)
            agentHook.pause.note(isRefusal: true, at: approvalDesk.monotonicNow())
        case .ended(.withdrawn), .ended(.changed), .ended(.failed):
            _ = reply(.notApproved)
        case .notAsked:
            _ = reply(.noDecision)
        }
    }
}
