import SwiftUI

private let palette = KitPalette.standard

struct ConnectingView: View {
    let store: WorkspaceStore
    let attempt: PendingConnectAttempt

    @State private var readyToken: UUID?

    private static let widestColumn: CGFloat = 360
    private static let secondTapTime: Duration = .milliseconds(600)

    private var way: MacWay {
        let host = store.pairedHosts.first { $0.publicKeyHex == attempt.hostPublicKeyHex }
        return host.flatMap { store.lobbyRoute(for: $0) ?? $0.parsedRoutes.first }.map(MacWay.init) ?? .wifi
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    WayDiagram(way: way, state: .looking).id(attempt.token)
                    Text("Connecting to \(attempt.hostName)...")
                        .kitType(.question)
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.center)
                    ProgressView()
                        .tint(palette.textAction.color)
                        .controlSize(.regular)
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
