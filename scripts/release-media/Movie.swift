import CoreGraphics
import Foundation

struct Movie {
    let file: URL
    let size: CGSize
    let framesPerSecond: Int
    let quality: Int

    func write(frames: Int, draw: (Int) throws -> CGImage) throws {
        let encoder = Process()
        encoder.executableURL = URL(filePath: "/usr/bin/env")
        encoder.arguments = arguments
        let input = Pipe()
        encoder.standardInput = input
        try encoder.run()
        for index in 0 ..< frames {
            let bytes = try autoreleasepool { try Data(Bitmap(draw(index)).bytes) }
            try input.fileHandleForWriting.write(contentsOf: bytes)
        }
        try input.fileHandleForWriting.close()
        encoder.waitUntilExit()
        guard encoder.terminationStatus == 0 else {
            throw MediaError(description: "ffmpeg stopped with \(encoder.terminationStatus)")
        }
    }

    private var arguments: [String] {
        [
            "ffmpeg", "-v", "error", "-y",
            "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "\(Int(size.width))x\(Int(size.height))",
            "-r", "\(framesPerSecond)", "-i", "-", "-an",
            "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,"
                + "setparams=color_primaries=bt709:color_trc=iec61966-2-1:colorspace=bt709:range=tv",
            "-c:v", "libx264", "-preset", "slow", "-tune", "animation", "-crf", "\(quality)", "-threads", "2",
            "-movflags", "+faststart", file.path()
        ]
    }
}
