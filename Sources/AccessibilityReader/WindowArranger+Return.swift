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
        for windowID in ledger.claimed(of: sessionID) {
            await giveBack(windowID, of: sessionID)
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

    private func giveBack(_ windowID: UInt32, of sessionID: UUID) async {
        var written: CGRect?
        for _ in 0 ..< Self.returnSteps {
            let areas = await displays()
            guard let window = ledger[sessionID, windowID], window.isClaimed else {
                return
            }
            guard areas.contains(where: { $0.uuid == window.home.uuid }) else {
                return forget(windowID, of: sessionID)
            }
            let place = WindowPlacement.returned(window.original, from: window.home, in: areas)
            do throws(WindowFailure) {
                let state = try port.state(of: window.element)
                guard !state.isFullScreen else {
                    return forget(windowID, of: sessionID)
                }
                guard place != written else {
                    if state.frame.isNear(place) || WindowPlacement.reachable(state.frame, in: areas) == state.frame {
                        forget(windowID, of: sessionID)
                    }
                    return
                }
                _ = try port.write(place, to: state, of: window.processID)
                written = place
            } catch {
                if error != .noAnswer {
                    forget(windowID, of: sessionID)
                }
                return
            }
        }
    }

    private func forget(_ windowID: UInt32, of sessionID: UUID) {
        ledger.change(windowID, of: sessionID) { $0 = nil }
    }
}
