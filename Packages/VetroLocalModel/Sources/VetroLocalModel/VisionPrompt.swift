import CoreGraphics
import Foundation
import llama

final class ImageEncoder {
    let weights: Weights
    let context: OpaquePointer

    init(files: VisionFiles) throws {
        let loaded = try Weights(file: files.language.file)
        try Task.checkCancellation()
        var options = mtmd_context_params_default()
        options.warmup = false
        options.image_max_tokens = 1024
        options.print_timings = false
        guard let context = mtmd_init_from_file(files.encoder.file.path, loaded.model, options) else {
            throw ModelError.invalidFile
        }
        guard mtmd_support_vision(context) else {
            mtmd_free(context)
            throw ModelError.invalidFile
        }
        self.context = context
        weights = loaded
    }

    deinit { mtmd_free(context) }
}

final class VisionPrompt {
    private let encoder: ImageEncoder
    private let chunks: OpaquePointer
    let count: Int

    init(encoder: ImageEncoder, image: CGImage, instruction: String, request: String) throws {
        self.encoder = encoder
        try Task.checkCancellation()
        let pixels = try Self.rgb(image)
        guard let bitmap = mtmd_bitmap_init(UInt32(image.width), UInt32(image.height), pixels) else {
            throw ModelError.inference
        }
        defer { mtmd_bitmap_free(bitmap) }
        guard let output = mtmd_input_chunks_init() else { throw ModelError.inference }
        let text = """
        <|im_start|>system
        \(instruction)<|im_end|>
        <|im_start|>user
        \(String(cString: mtmd_default_marker()))
        \(Weights.quote(request))<|im_end|>
        <|im_start|>assistant

        """
        let result = text.withCString { pointer in
            var media: OpaquePointer? = bitmap
            var input = mtmd_input_text(
                text: pointer,
                text_len: text.utf8.count,
                add_special: false,
                parse_special: true
            )
            return mtmd_tokenize(encoder.context, output, &input, &media, 1)
        }
        guard result == 0 else {
            mtmd_input_chunks_free(output)
            throw ModelError.inference
        }
        chunks = output
        count = mtmd_helper_get_n_tokens(output)
        guard (1 ... 3072).contains(count) else { throw ModelError.tooLong }
    }

    deinit { mtmd_input_chunks_free(chunks) }

    func evaluate(in context: OpaquePointer) throws -> llama_pos {
        try Task.checkCancellation()
        var next: llama_pos = 0
        let result = mtmd_helper_eval_chunks(encoder.context, context, chunks, 0, 0, 512, true, &next)
        try Task.checkCancellation()
        guard result == 0, next > 0, next == mtmd_helper_get_n_pos(chunks) else { throw ModelError.inference }
        return next
    }

    static func rgb(_ image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw ModelError.inference }
        let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let canvas = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: flags
        ), let data = canvas.data else { throw ModelError.inference }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(frame)
        canvas.draw(image, in: frame)
        defer { withExtendedLifetime(canvas) {} }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var output = [UInt8](repeating: 0, count: width * height * 3)
        for index in 0 ..< width * height {
            output[3 * index] = pixels[4 * index]
            output[3 * index + 1] = pixels[4 * index + 1]
            output[3 * index + 2] = pixels[4 * index + 2]
        }
        return output
    }
}
