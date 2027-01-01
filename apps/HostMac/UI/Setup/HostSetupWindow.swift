import AppKit
import Observation
import SwiftUI

func setupWindowOrigin(window: NSSize, visible: NSRect, isBesideSettings: Bool) -> NSPoint {
    let x = isBesideSettings ? visible.maxX - window.width : visible.midX - window.width / 2
    return NSPoint(x: max(visible.minX, x), y: max(visible.minY, visible.midY - window.height / 2))
}

@MainActor
final class HostSetupWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var controller: HostSessionController?
    private var lifecycleStore: HostAppLifecycleStore?

    func follow(_ controller: HostSessionController, lifecycleStore: HostAppLifecycleStore) {
        (self.controller, self.lifecycleStore) = (controller, lifecycleStore)
        controller.saveOpenSetup()
        watch(controller)
        if controller.sharing.setup.isOpen {
            show()
        }
    }

    func show() {
        guard let controller, let lifecycleStore, controller.sharing.setup.isOpen else {
            return
        }
        let shown = window ?? makeWindow(controller, lifecycleStore)
        window = shown
        shown.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    func stepAside() {
        guard let window, window.isVisible, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
            return
        }
        window.setFrameOrigin(setupWindowOrigin(window: window.frame.size, visible: visible, isBesideSettings: true))
    }

    private func watch(_ controller: HostSessionController) {
        let isOpen = withObservationTracking {
            controller.sharing.setup.isOpen
        } onChange: { [weak self, weak controller] in
            Task { @MainActor in
                if let self, let controller {
                    self.watch(controller)
                }
            }
        }
        NSApplication.shared.setActivationPolicy(isOpen ? .regular : .accessory)
        if !isOpen {
            window?.close()
        }
    }

    func windowWillClose(_: Notification) {
        window?.contentView = nil
        window = nil
        if let controller {
            Task { await controller.setupWindowDidClose() }
        }
    }

    private func makeWindow(_ controller: HostSessionController, _ store: HostAppLifecycleStore) -> NSWindow {
        let made = NSWindow(
            contentRect: NSRect(origin: .zero, size: HostSetupView.size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        made.title = "Set Up Vetro"
        made.titleVisibility = .hidden
        made.titlebarAppearsTransparent = true
        made.isMovableByWindowBackground = true
        made.isReleasedWhenClosed = false
        made.isRestorable = false
        made.delegate = self
        made.collectionBehavior = [.moveToActiveSpace]
        let content = NSHostingView(rootView: HostSetupView(controller: controller, lifecycleStore: store))
        content.sizingOptions = []
        content.safeAreaRegions = []
        made.contentView = content
        made.setContentSize(HostSetupView.size)
        if let visible = NSScreen.main?.visibleFrame {
            made.setFrameOrigin(setupWindowOrigin(window: made.frame.size, visible: visible, isBesideSettings: false))
        }
        return made
    }
}
