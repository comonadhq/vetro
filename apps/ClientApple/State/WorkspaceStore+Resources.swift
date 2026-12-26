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
            await startResourceWatch()
        }
    }

    func askForOneResourceSample() async {
        guard connectionState.isConnected, !productivity.isResourceWatchActive else {
            return
        }
        await startResourceWatch()
    }

    private func startResourceWatch() async {
        productivity.isResourceWatchActive = true
        productivity.hasResourceSample = false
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
        saveStatusOfConnectedHost(snapshot, hasLoad: productivity.hasResourceSample)
        productivity.hasResourceSample = true
        if productivity.isResourceWatchActive, !isResourceSheetPresented {
            productivity.isResourceWatchActive = false
            await sendControlMessage(.setResourceWatch(enabled: false))
        }
    }
}
