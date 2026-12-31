import AVFoundation
import SwiftUI
import UIKit

enum CameraAccess: Equatable, Sendable {
    case ready
    case asking
    case off
    case missing

    static var now: Self {
        guard AVCaptureDevice.default(for: .video) != nil else {
            return .missing
        }
        return switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .ready
        case .notDetermined: .asking
        case .denied, .restricted: .off
        @unknown default: .off
        }
    }

    static func answer() async -> Self {
        await AVCaptureDevice.requestAccess(for: .video) ? .ready : .off
    }
}

struct CameraPreview: UIViewControllerRepresentable {
    let isFrozen: Bool
    let onScannedCode: (String) -> Void
    let onCameraError: (ClientPairingError) -> Void

    func makeUIViewController(context _: Context) -> QRCameraCaptureViewController {
        QRCameraCaptureViewController(onScannedCode: onScannedCode, onCameraError: onCameraError)
    }

    func updateUIViewController(_ controller: QRCameraCaptureViewController, context _: Context) {
        controller.setFrozen(isFrozen)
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
final class QRCameraCaptureViewController: UIViewController {
    private let onCameraError: (ClientPairingError) -> Void
    private let runner = CameraSessionRunner()
    private let metadataDelegate: MetadataRelay
    private var previewLayer: AVCaptureVideoPreviewLayer?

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

    func setFrozen(_ isFrozen: Bool) {
        previewLayer?.connection?.isEnabled = !isFrozen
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
        guard let device = AVCaptureDevice.default(for: .video) else {
            return
        }
        guard let input = try? AVCaptureDeviceInput(device: device), captureSession.canAddInput(input) else {
            onCameraError(.cameraFailed)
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

    init(onQRCode: @escaping (String) -> Void) {
        self.onQRCode = onQRCode
    }

    func metadataOutput(
        _: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from _: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.isEmpty
        else {
            return
        }
        onQRCode(value)
    }
}
