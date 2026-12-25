import CoreProtocol
import Foundation

public extension WindowArranger {
    func followDisplay(_ sessionID: UUID, mayWrite: @Sendable () -> Bool) async {
        await port.pause(for: Self.settleTime)
        let areas = await displays()
        let followers = ledger.followers(of: sessionID)
        ledger.follow(sessionID, in: port.sightings(), areas: areas)
        await keepReachable(followers, of: sessionID, mayWrite: mayWrite)
    }

    func returnClaimedWindows(of sessionID: UUID) async {
        let areas = await displays()
        for (windowID, window) in ledger.claimed(of: sessionID) where giveBack(window, areas: areas) {
            ledger.change(windowID, of: sessionID) { $0 = nil }
        }
    }
}

extension WindowArranger {
    func keepReachable(_ windowIDs: [UInt32], of sessionID: UUID, mayWrite: () -> Bool) async {
        let areas = await displays()
        for windowID in windowIDs {
            guard let window = ledger[sessionID, windowID],
                  let state = try? port.state(of: window.element), !state.isFullScreen
            else {
                continue
            }
            let place = WindowPlacement.reachable(state.frame, in: areas)
            guard place != state.frame, mayWrite(),
                  let frame = try? port.write(place, to: state, of: window.processID)
            else {
                continue
            }
            ledger.change(windowID, of: sessionID) { window in
                window?.placed = frame
                window?.wanted = nil
            }
        }
    }

    private func giveBack(_ window: MovedWindow, areas: [DisplayArea]) -> Bool {
        guard let home = areas.first(where: { $0.uuid == window.home.uuid }) else {
            return true
        }
        let frame = window.original.offsetBy(
            dx: home.frame.minX - window.home.frame.minX,
            dy: home.frame.minY - window.home.frame.minY
        )
        do throws(WindowFailure) {
            let state = try port.state(of: window.element)
            if !state.isFullScreen {
                _ = try port.write(frame, to: state, of: window.processID)
            }
            return true
        } catch {
            return error != .noAnswer
        }
    }
}
