import CoreProtocol
import Foundation

extension WorkspaceStore {
    var isResourceSheetPresented: Bool {
        productivity.isResourceSheetPresented
    }

    var latestResourceSnapshot: HostResourceSnapshot? {
        productivity.latestResourceSnapshot
    }

    func openResourceSheet() async {
        guard connectionState.isConnected else {
            return
        }
        productivity.isResourceSheetPresented = true
        if !productivity.isResourceWatchActive {
            productivity.isResourceWatchActive = true
            await sendControlMessage(.setResourceWatch(enabled: true))
        }
    }

    func askForOneResourceSample() async {
        guard connectionState.isConnected, !productivity.isResourceWatchActive else {
            return
        }
        productivity.isResourceWatchActive = true
        await sendControlMessage(.setResourceWatch(enabled: true))
    }

    func closeResourceSheet() async {
        productivity.isResourceSheetPresented = false
        forgetOpenApps()
        guard productivity.isResourceWatchActive else {
            return
        }
        productivity.isResourceWatchActive = false
        if connectionState.isConnected {
            await sendControlMessage(.setResourceWatch(enabled: false))
        }
    }

    func handleIncomingResourceSnapshot(_ snapshot: HostResourceSnapshot) async {
        productivity.latestResourceSnapshot = snapshot
        noteBattery(snapshot.battery)
        if productivity.isResourceWatchActive, !isResourceSheetPresented {
            productivity.isResourceWatchActive = false
            await sendControlMessage(.setResourceWatch(enabled: false))
        }
    }
}
