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

    func endReturn(_ windowIDs: [UInt32], of sessionID: UUID) async {
        let areas = await displays()
        let slow = windowIDs.filter { claimedWindow($0, of: sessionID, in: areas) != nil }
        await keepReachable(slow, of: sessionID) { true }
        for windowID in slow {
            forget(windowID, of: sessionID)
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
            guard let window = claimedWindow(windowID, of: sessionID, in: areas) else {
                return
            }
            guard let home = areas.first(where: { $0.uuid == window.home.uuid }) else {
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
                ledger.change(windowID, of: sessionID) { $0?.wanted = place }
                let frame = try port.write(place, to: state, of: window.processID)
                ledger.change(windowID, of: sessionID) { window in
                    window?.placed = frame
                    window?.visited = home
                }
                written = place
            } catch {
                if error != .noAnswer {
                    forget(windowID, of: sessionID)
                }
                return
            }
        }
    }

    private func claimedWindow(_ windowID: UInt32, of sessionID: UUID, in areas: [DisplayArea]) -> MovedWindow? {
        guard let element = ledger[sessionID, windowID]?.element else {
            return nil
        }
        let sighting = port.sightings().first { $0.windowID == windowID }
        let frame = sighting?.frame ?? (try? port.state(of: element))?.frame
        return ledger.claimed(windowID, of: sessionID, at: frame, in: areas)
    }

    private func forget(_ windowID: UInt32, of sessionID: UUID) {
        ledger.change(windowID, of: sessionID) { window in
            if window?.isClaimed == true {
                window = nil
            }
        }
    }
}
