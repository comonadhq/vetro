import SwiftUI

private let palette = KitPalette.standard

struct ConnectingView: View {
    let store: WorkspaceStore
    let attempt: PendingConnectAttempt

    @State private var readyToken: UUID?

    private static let widestColumn: CGFloat = 360
    private static let secondTapTime: Duration = .milliseconds(600)

    @ViewBuilder
    private var mac: some View {
        let host = store.pairedHosts.first { $0.publicKeyHex == attempt.hostPublicKeyHex }
        let icon = host.map { store.macGlyph(for: $0) }
        if let artwork = icon?.artwork {
            MacAppTile(artwork: artwork, size: 120)
        } else {
            Image(systemName: icon?.systemImage ?? MacDeviceKind.desktop.systemImage)
                .font(.system(size: 72))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    mac
                    Text("Connecting to \(attempt.hostName)...")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.center)
                    ProgressView()
                        .controlSize(.large)
                    stopButton
                        .padding(.top, 18)
                }
                .frame(maxWidth: Self.widestColumn)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(palette.canvas.color.ignoresSafeArea())
        .accessibilityIdentifier("workspace.connecting")
        .task(id: attempt.token) {
            guard await (try? Task.sleep(for: Self.secondTapTime)) != nil else {
                return
            }
            readyToken = attempt.token
        }
    }

    private var stopButton: some View {
        Button {
            Task {
                if store.returnMac == nil {
                    await store.cancelPendingConnect(token: attempt.token)
                } else {
                    await store.returnToMac()
                }
            }
        } label: {
            Group {
                if let mac = store.returnMac {
                    Text("Back to \(mac.hostName)")
                } else {
                    Text("Cancel")
                }
            }
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(minWidth: 180, minHeight: 34)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .allowsHitTesting(readyToken == attempt.token)
        .accessibilityIdentifier("connecting.stop")
    }
}
