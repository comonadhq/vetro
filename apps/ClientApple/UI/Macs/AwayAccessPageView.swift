import SwiftUI
import TransportCore
import UIKit

private let palette = KitPalette.standard

enum AwayPageAction: Equatable, Sendable {
    case openMac
    case stayInSession
    case remind
    case connectDevice
    case signIn
    case solve(TailnetReach)
    case done

    init(step: AwayStep, isHere: Bool, isInSession: Bool = false) {
        self = switch step {
        case .setUpMac where isInSession: .stayInSession
        case .setUpMac: isHere ? .openMac : .remind
        case .connectDevice(.signIn): isHere ? .connectDevice : .signIn
        case let .connectDevice(reach): .solve(reach)
        case .ready: .done
        }
    }
}

struct AwayAccessPageView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let signsIn: Bool
    let onSignIn: () -> Void
    var onBack: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    private var mac: PairedHostRecord {
        store.pairedHosts.first { $0.publicKeyHex == host.publicKeyHex } ?? host
    }

    private var action: AwayPageAction {
        AwayPageAction(
            step: store.awayStep(of: mac),
            isHere: store.isHere(mac),
            isInSession: store.isInSession(with: mac)
        )
    }

    var body: some View {
        if signsIn {
            TailnetSignInSheetView(store: store, mac: mac)
        } else {
            page
        }
    }

    private var page: some View {
        KitSheet(title: "Use \(mac.hostName) from anywhere", onBack: onBack, onClose: { dismiss() }, content: {
            KitScrollPage {
                KitCard {
                    WayRow(
                        way: .wifi,
                        isReady: true,
                        title: "At home: Wi-Fi",
                        line: store.isHere(mac) ? "Same network. This works now." : "Same network. Nothing to set up."
                    )
                    WayRow(
                        way: .tailscale,
                        isReady: action == .done,
                        title: action == .done ? "Away: Ready" : "Away: Tailscale",
                        line: """
                        A private line between your own devices. You need an account with them, but not their app. \
                        They cannot read what it carries.
                        """
                    )
                }
                nextStep
                KitFooter(text: "\(mac.hostName) must be awake to answer. Vetro is not made by Tailscale.")
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { buttons }
        })
    }

    @ViewBuilder
    private var nextStep: some View {
        switch action {
        case .openMac, .remind, .stayInSession:
            KitSection(header: "First, on \(mac.hostName)") {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue),
                    title: "Open Settings in Vetro, then Remote Access. Click Sign In to Tailscale.",
                    subtitle: action == .stayInSession
                        ? "This device then learns the rest by itself, while this Session is open."
                        : "Then open \(mac.hostName) here one time on its Wi-Fi. This device learns the rest by itself."
                )
            }
        case .connectDevice, .signIn:
            if let account = mac.signerLoginName {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "person.crop.circle", tint: .blue),
                        verbatimTitle: String(localized: "\(mac.hostName) uses \(account).")
                    )
                }
            }
        case let .solve(reach):
            TailnetJoinCardView(store: store, reach: reach, hostName: mac.hostName, retryHost: mac)
        case .done:
            EmptyView()
        }
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            switch action {
            case .openMac:
                primary("Open \(mac.hostName)") {
                    dismiss()
                    store.openMac(mac)
                }
                notNow
            case .remind:
                primary("Remind Me at the Mac") {
                    store.setAwayWish(.remind, for: mac)
                    dismiss()
                }
                notNow
            case .connectDevice:
                primary("Connect This \(UIDevice.current.model)") {
                    if store.needsSessionForSignIn(to: mac) {
                        dismiss()
                        store.connectThisDevice(to: mac)
                    } else {
                        onSignIn()
                    }
                }
                notNow
            case .signIn:
                primary(TailnetJoinAction.signIn.title, action: onSignIn)
                notNow
            case .solve:
                notNow
            case .stayInSession, .done:
                primary("Done") { dismiss() }
            }
        }
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background { KitBottomEdge() }
    }

    private func primary(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        KitPrimaryButton(title: title, action: action)
            .accessibilityIdentifier("away.primary")
    }

    private var notNow: some View {
        Button { dismiss() } label: {
            Text("Not Now")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("away.notNow")
    }
}

private struct WayRow: View {
    let way: MacWay
    let isReady: Bool
    let title: LocalizedStringResource
    let line: LocalizedStringResource

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WayDiagram(way: way, state: isReady ? .works : .notSetUp)
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                if isReady {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(KitTint.green.color)
                        .accessibilityHidden(true)
                }
            }
            Text(line)
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
