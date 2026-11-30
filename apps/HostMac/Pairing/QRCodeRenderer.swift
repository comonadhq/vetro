import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

enum QRCodeRenderer {
    static func renderCGImage(from payload: String, scale: CGFloat = 8) -> CGImage? {
        guard !payload.isEmpty, scale > 0 else {
            return nil
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else {
            return nil
        }
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(transformed, from: transformed.extent)
    }
}
