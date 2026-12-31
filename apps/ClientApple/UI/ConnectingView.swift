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
                    ConnectionGuide { mac }.id(attempt.token)
                    Text("Connecting to \(attempt.hostName)...")
                        .font(.title2.weight(.bold))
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

private struct ConnectionGuide<Mac: View>: View {
    @ViewBuilder let mac: Mac
    @Environment(\.vetroOptics) private var optics
    @State private var started = false

    var body: some View {
        let moving = optics.motion == .full
        HStack(spacing: 6) {
            VetroMark(open: started || !moving ? 1 : 0, onDark: true)
                .frame(width: 38, height: 38)
                .frame(width: 64, height: 64)
                .background(KitRGB(hex: 0x0A0A0A).color, in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.22)))
                .animation(moving ? .easeInOut(duration: 0.45) : nil, value: started)
            Capsule()
                .fill(palette.textAction.color.opacity(0.32))
                .frame(minWidth: 16, maxWidth: 68, minHeight: 2, maxHeight: 2)
                .overlay {
                    if moving {
                        GeometryReader { line in
                            Capsule().fill(palette.textAction.color)
                                .frame(width: 28)
                                .offset(x: started ? line.size.width : -28)
                                .animation(
                                    .easeInOut(duration: 1.1).delay(0.25).repeatForever(autoreverses: false),
                                    value: started
                                )
                        }
                        .clipped()
                    }
                }
            mac.frame(width: 120, height: 120)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
        .onAppear { started = true }
    }
}
