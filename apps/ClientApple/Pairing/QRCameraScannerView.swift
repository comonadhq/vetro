import AVFoundation
import SwiftUI
import UIKit

struct QRCameraScannerView: View {
    static let manualEntryButtonTitle: LocalizedStringResource = "Enter Details Instead"

    let resetToken: Int
    let onScannedCode: (String) -> Void
    let onCameraError: (ClientPairingError) -> Void

    @State private var authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        if AVCaptureDevice.default(for: .video) == nil {
            ContentUnavailableView(
                "Camera Unavailable",
                systemImage: "qrcode.viewfinder",
                description: Text("Tap “\(Self.manualEntryButtonTitle)” to type the details or paste the pairing link.")
            )
        } else {
            switch authorizationStatus {
            case .authorized:
                CameraPreviewRepresentable(
                    resetToken: resetToken,
                    onScannedCode: onScannedCode,
                    onCameraError: onCameraError
                )
            case .notDetermined:
                ProgressView("Requesting camera access...")
                    .task {
                        let granted = await AVCaptureDevice.requestAccess(for: .video)
                        authorizationStatus = granted ? .authorized : .denied
                        if !granted {
                            onCameraError(.cameraPermissionDenied)
                        }
                    }
            case .denied, .restricted:
                ContentUnavailableView(
                    "Camera Access Denied",
                    systemImage: "camera.fill",
                    description: Text("Allow camera access in Settings, or tap “\(Self.manualEntryButtonTitle)”.")
                )
            @unknown default:
                ContentUnavailableView(
                    "Camera Unavailable",
                    systemImage: "qrcode.viewfinder",
                    description: Text("Tap “\(Self.manualEntryButtonTitle)” to pair with your Mac.")
                )
            }
        }
    }
}

private struct CameraPreviewRepresentable: UIViewControllerRepresentable {
    let resetToken: Int
    let onScannedCode: (String) -> Void
    let onCameraError: (ClientPairingError) -> Void

    func makeUIViewController(context _: Context) -> QRCameraCaptureViewController {
        QRCameraCaptureViewController(onScannedCode: onScannedCode, onCameraError: onCameraError)
    }

    func updateUIViewController(_ controller: QRCameraCaptureViewController, context _: Context) {
        controller.applyResetToken(resetToken)
    }
}

private final class CameraSessionRunner: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.client.camera")

    func start() {
        queue.async { [self] in
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }
}

@MainActor
private final class QRCameraCaptureViewController: UIViewController {
    private let onCameraError: (ClientPairingError) -> Void
    private let runner = CameraSessionRunner()
    private let metadataDelegate: MetadataRelay
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var appliedResetToken = 0

    func applyResetToken(_ token: Int) {
        guard token != appliedResetToken else {
            return
        }
        appliedResetToken = token
        metadataDelegate.reset()
    }

    init(
        onScannedCode: @escaping (String) -> Void,
        onCameraError: @escaping (ClientPairingError) -> Void
    ) {
        self.onCameraError = onCameraError
        metadataDelegate = MetadataRelay(onQRCode: onScannedCode)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for QRCameraCaptureViewController")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureCaptureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        runner.start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        runner.stop()
    }

    private func configureCaptureSession() {
        let captureSession = runner.session
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              captureSession.canAddInput(input)
        else {
            onCameraError(.cameraPermissionDenied)
            return
        }
        captureSession.addInput(input)
        let metadataOutput = AVCaptureMetadataOutput()
        guard captureSession.canAddOutput(metadataOutput) else {
            return
        }
        captureSession.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(metadataDelegate, queue: .main)
        metadataOutput.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
    }
}

private final class MetadataRelay: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    private let onQRCode: (String) -> Void
    private var didEmit = false

    init(onQRCode: @escaping (String) -> Void) {
        self.onQRCode = onQRCode
    }

    func reset() {
        didEmit = false
    }

    func metadataOutput(
        _: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from _: AVCaptureConnection
    ) {
        guard !didEmit,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.isEmpty
        else {
            return
        }
        didEmit = true
        onQRCode(value)
    }
}
