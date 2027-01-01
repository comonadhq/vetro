import SwiftUI

enum PendingRootSheet: Equatable, Sendable {
    case connect(PairedHostRecord)
    case planPage
    case tailnetSignIn(TailnetSignInSheet)
    case macDetails(PairedHostRecord)
    case endOfSample
}

extension WorkspaceRootView {
    func dismissSheetsExceptPairing(
        keepsPlanPage: Bool,
        keepsCleanup: Bool = false,
        keepsPhotos: Bool = false,
        keepsPages: Bool = false
    ) {
        if !keepsPages {
            store.openPage = nil
            store.tailnetSignInSheet = nil
            store.leftPages = LeftPages()
        }
        isToolFanOpen = false
        isMacPanelPresented = false
        store.closeMenuSearch()
        store.closeShortcutEditor()
        store.setGamepadSheet(isPresented: false)
        if !keepsPhotos {
            store.closePhotos()
        }
        pendingSheet = nil
        showingFileImporter = false
        store.displayFocusState.isDisplayFocusSheetPresented = false
        Task { await store.closeResourceSheet() }
        store.closeHostUpdateSheet()
        if !keepsCleanup {
            Task { await store.closeOpenCareSheet() }
        }
        store.dismissSleepConfirmation()
        if !keepsPlanPage {
            store.replacePlanPage()
        }
    }
}

extension WorkspaceRootView {
    func pairingSheetDidClose() {
        store.pendingTailnetPairing = nil
        presentPendingSheet()
    }

    func presentPendingSheet() {
        if !store.hasOpenPage {
            store.leftPages = LeftPages()
        }
        guard !store.faceIDLockController.shouldBlockVideoFrames, let next = pendingSheet else {
            pendingSheet = nil
            return
        }
        pendingSheet = nil
        store.open(next)
    }
}

extension WorkspaceStore {
    func open(_ next: PendingRootSheet) {
        switch next {
        case let .connect(host):
            Task {
                if !faceIDLockController.shouldBlockVideoFrames {
                    openMac(host)
                }
            }
        case .planPage:
            openPlanPageAfterSettings()
        case let .tailnetSignIn(sheet):
            openTailnetSignIn(sheet)
        case let .macDetails(host):
            showMac(host)
        case .endOfSample:
            sampleReceiver?.end()
        }
    }
}
