import AppKit
import Observation
import SwiftUI

@MainActor
final class SignInApprovalPanelController {
    private var panel: NSPanel?

    func follow(_ controller: HostSessionController) {
        let prompt = withObservationTracking {
            controller.signInApproval.prompt
        } onChange: { [weak self, weak controller] in
            Task { @MainActor in
                guard let self, let controller else {
                    return
                }
                self.follow(controller)
            }
        }
        show(prompt, controller: controller)
    }

    private func show(_ prompt: SignInApprovalPrompt?, controller: HostSessionController) {
        guard let prompt else {
            panel?.orderOut(nil)
            return
        }
        let content = NSHostingView(rootView: SignInApprovalPromptView(
            prompt: prompt,
            onOpen: { [weak controller] in controller?.openSignInApproval(promptID: prompt.id) },
            onDismiss: { [weak controller] in controller?.dismissSignInApproval(promptID: prompt.id) }
        ))
        let shown = panel ?? makePanel()
        shown.contentView = content
        shown.setContentSize(content.fittingSize)
        if let screenFrame = NSScreen.main?.visibleFrame {
            shown.setFrameOrigin(NSPoint(
                x: screenFrame.maxX - shown.frame.width - 16,
                y: screenFrame.maxY - shown.frame.height - 16
            ))
        }
        shown.orderFrontRegardless()
        panel = shown
    }

    private func makePanel() -> NSPanel {
        let made = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        made.title = "Vetro Host"
        made.titleVisibility = .hidden
        made.titlebarAppearsTransparent = true
        made.isMovableByWindowBackground = true
        made.hidesOnDeactivate = false
        made.becomesKeyOnlyIfNeeded = true
        made.level = .floating
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            made.standardWindowButton(button)?.isHidden = true
        }
        return made
    }
}

struct SignInApprovalPromptView: View {
    let prompt: SignInApprovalPrompt
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text("Vetro Host")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("\(prompt.clientName) asks to sign in")
                    .font(.title3.weight(.semibold))
                Text("\(prompt.hostName) can open the sign-in page of \(prompt.clientName) in your browser.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            destination
            Text("Open it only if you started sign-in on \(prompt.clientName).")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Don't Open", action: onDismiss)
                Button("Open Sign-In Page", action: onOpen)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 20)
        .frame(width: 360, alignment: .leading)
    }

    private var destination: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(.green)
            Text(verbatim: "login.tailscale.com")
                .font(.callout.monospaced())
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Opens login.tailscale.com")
    }
}
