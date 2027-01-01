import SwiftUI

private let palette = KitPalette.standard

struct ConnectingView: View {
    let store: WorkspaceStore
    let attempt: PendingConnectAttempt
    var helpTime: Duration = .seconds(4)

    @State private var readyToken: UUID?
    @State private var slowToken: UUID?
    @Environment(\.vetroOptics) private var optics

    private static let widestColumn: CGFloat = 360
    private static let secondTapTime: Duration = .milliseconds(600)

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    WayDiagram(way: attempt.way, state: .looking).id(attempt.token)
                    Text("Connecting to \(attempt.hostName)...")
                        .kitType(.question)
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.center)
                    if slowToken == attempt.token {
                        Text("Still trying. Is \(attempt.hostName) awake?")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .multilineTextAlignment(.center)
                            .transition(.opacity)
                    }
                    if optics.motion != .full {
                        ProgressView()
                            .tint(palette.textAction.color)
                            .controlSize(.regular)
                    }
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
            guard await (try? Task.sleep(for: max(helpTime - Self.secondTapTime, .zero))) != nil else {
                return
            }
            withAnimation { slowToken = attempt.token }
        }
        .kitAnnouncing(slowToken == attempt.token ? "Still trying. Is \(attempt.hostName) awake?" : nil)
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
