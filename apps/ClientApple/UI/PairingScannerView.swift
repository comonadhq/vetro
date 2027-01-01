import SwiftUI

private let palette = KitPalette.standard

struct ScannedMac: Equatable {
    let name: String
    var digits: String?
    var isPaired = false
}

enum ScannerFace: Equatable {
    case camera(CameraAccess)
    case stopped
    case found(ScannedMac)

    init(camera: CameraAccess, needsTap: Bool, found: ScannedMac?) {
        self = if let found {
            .found(found)
        } else if camera == .ready, needsTap {
            .stopped
        } else {
            .camera(camera)
        }
    }

    var found: ScannedMac? {
        if case let .found(mac) = self { mac } else { nil }
    }

    var hasViewfinder: Bool {
        switch self {
        case .camera(.ready), .stopped, .found: true
        case .camera: false
        }
    }
}

struct PairingScannerView: View {
    nonisolated static let markSide: CGFloat = 132

    let face: ScannerFace
    let hasPicture: Bool
    let onScannedCode: (String) -> Void
    let onCameraError: (ClientPairingError) -> Void
    let onScanAgain: () -> Void
    let onPaste: () -> Void

    @Environment(\.vetroOptics) private var optics

    var body: some View {
        palette.card.color
            .aspectRatio(1, contentMode: .fit)
            .overlay { background }
            .overlay {
                if let mac = face.found {
                    FoundMacView(mac: mac)
                        .transition(optics.motion == .full ? .scale(scale: 1.35).combined(with: .opacity) : .opacity)
                }
            }
            .overlay { corners }
            .clipShape(.rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
            .animation(.easeInOut(duration: optics.motion == .full ? 0.35 : 0.2), value: face)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .sensoryFeedback(trigger: face.found) { previous, next in
                next != nil && (previous == nil || next?.isPaired == true) ? .success : nil
            }
    }

    @ViewBuilder
    private var background: some View {
        switch face {
        case .camera(.asking):
            ProgressView()
        case .camera(.off):
            CameraHelpView(
                title: "Vetro cannot use the camera",
                line: "It needs the camera one time, to scan the code on your Mac."
            ) {
                OpenSettingsButton()
            }
        case .camera(.missing):
            CameraHelpView(
                title: "This device has no camera",
                line: "Copy the pairing link on your Mac, then paste it here."
            ) {
                CameraHelpButton(title: "Paste the Pairing Link", action: onPaste)
            }
        case .stopped:
            StoppedScannerView(onScan: onScanAgain)
        case .camera(.ready), .found:
            if hasPicture {
                CameraPreview(isFrozen: face.found != nil, onScannedCode: onScannedCode, onCameraError: onCameraError)
                    .overlay { Color.black.opacity(face.found == nil ? 0 : 0.62) }
                    .accessibilityHidden(true)
            } else {
                Color.black
            }
        }
    }

    @ViewBuilder
    private var corners: some View {
        if face.hasViewfinder {
            let isClosed = face.found != nil && optics.motion == .full
            ViewfinderCorners(closing: isClosed ? 1 : 0)
                .stroke(KitTint.blue.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .opacity(face.found == nil ? 1 : 0)
                .accessibilityHidden(true)
        }
    }
}

private struct FoundMacView: View {
    let mac: ScannedMac

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsMark: true)
            content(showsMark: false)
            ScrollView { content(showsMark: false) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pairing.found")
    }

    private func content(showsMark: Bool) -> some View {
        VStack(spacing: 10) {
            if showsMark {
                PairingReticle(side: PairingScannerView.markSide)
                    .overlay {
                        Circle()
                            .trim(from: 0, to: mac.isPaired ? 1 : 0)
                            .stroke(KitTint.green.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
            }
            if mac.isPaired {
                Label("\(mac.name) is paired", systemImage: "checkmark.circle.fill")
                    .font(.headline)
            } else {
                Text(verbatim: mac.name).font(.headline)
                if let digits = mac.digits {
                    Text(verbatim: digits)
                        .font(.largeTitle.monospacedDigit().bold())
                        .accessibilityLabel(Text(verbatim: digits.map(String.init).joined(separator: " ")))
                    Text("Does your Mac show the same number?")
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Pairing...")
                    }
                }
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .tint(.white)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(KitMetrics.rowInset)
        .environment(\.colorScheme, .dark)
    }
}

private struct CameraHelpView<Action: View>: View {
    let title: LocalizedStringResource
    let line: LocalizedStringResource
    @ViewBuilder let action: Action

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 10) {
            Image(systemName: "camera.fill")
                .font(.largeTitle)
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            Text(line)
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary.color)
            action.padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(KitMetrics.rowInset)
        .frame(maxWidth: .infinity)
    }
}

private struct OpenSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        CameraHelpButton(title: "Open Settings") {
            AppSettings.url.map { openURL($0) }
        }
    }
}

private struct CameraHelpButton: View {
    let title: LocalizedStringResource
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .padding(.horizontal, 12)
        }
        .buttonStyle(.glassProminent)
        .tint(KitTint.blue.color)
        .controlSize(.large)
    }
}

private struct StoppedScannerView: View {
    let onScan: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            CameraHelpButton(title: "Scan the Code", action: onScan)
                .accessibilityIdentifier("pairing.scanButton")
        }
        .padding(KitMetrics.rowInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ViewfinderCorners: Shape {
    var closing: CGFloat

    var animatableData: CGFloat {
        get { closing }
        set { closing = newValue }
    }

    func path(in bounds: CGRect) -> Path {
        let open = bounds.insetBy(dx: 24, dy: 24)
        let closed = CGRect(
            x: bounds.midX - PairingScannerView.markSide / 2,
            y: bounds.midY - PairingScannerView.markSide / 2,
            width: PairingScannerView.markSide,
            height: PairingScannerView.markSide
        )
        let rect = CGRect(
            x: open.minX + (closed.minX - open.minX) * closing,
            y: open.minY + (closed.minY - open.minY) * closing,
            width: open.width + (closed.width - open.width) * closing,
            height: open.height + (closed.height - open.height) * closing
        )
        let arm = min(rect.width, rect.height) * 0.16
        var path = Path()
        for (corner, horizontal, vertical) in [
            (CGPoint(x: rect.minX, y: rect.minY), arm, arm),
            (CGPoint(x: rect.maxX, y: rect.minY), -arm, arm),
            (CGPoint(x: rect.minX, y: rect.maxY), arm, -arm),
            (CGPoint(x: rect.maxX, y: rect.maxY), -arm, -arm)
        ] {
            path.move(to: CGPoint(x: corner.x, y: corner.y + vertical))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x + horizontal, y: corner.y))
        }
        return path
    }
}
