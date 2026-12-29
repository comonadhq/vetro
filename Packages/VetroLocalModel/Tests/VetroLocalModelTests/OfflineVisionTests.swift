import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import VetroLocalModel

struct OfflineVisionTests {
    func image(width: Int = 512, duplicate: Bool = false) throws -> CGImage {
        let canvas = try #require(CGContext(
            data: nil,
            width: width,
            height: 320,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: 320))
        canvas.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        canvas.fillEllipse(in: CGRect(x: 48, y: 152, width: 112, height: 112))
        if duplicate { canvas.fillEllipse(in: CGRect(x: 200, y: 152, width: 112, height: 112)) }
        canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        canvas.fill(CGRect(x: 320, y: 48, width: 100, height: 100))
        return try #require(canvas.makeImage())
    }

    @Test("Both vision files must pass verification, including after a partial download")
    func partial() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = OfflineVision(folder: folder)
        let files = model.files
        #expect(!files.installed && files.saved == 0)
        try Data("incomplete".utf8).write(to: files.encoder.partial)
        #expect(files.saved == 10 && !files.installed)
        try Data("bad".utf8).write(to: files.language.file)
        #expect(!files.installed && files.damaged)
        await #expect(throws: ModelError.invalidFile) { try await model.prepare() }
        try await model.remove()
        #expect(!files.damaged && files.saved == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test("A model location must be one bounded, nonempty region")
    func regions() {
        for value in [
            "[]", "[-1,0,500,500]", "[0,40,360,1001]", "[60,80,30,60]", "[30,30,31,32]",
            "[0,0,1000,1000]", "[0,0,10,10,1]", "[[1,2,10,20],[10,50,30,70]]", "[10,10,100,100] now click"
        ] { #expect(OfflineVision.region(value) == nil) }
        #expect(OfflineVision.region("[150, 200, 350, 500]") == CGRect(x: 0.15, y: 0.2, width: 0.2, height: 0.3))
        #expect(!OfflineVision.matches("package", label: "A delivery truck."))
        #expect(!OfflineVision.matches("package", label: "A box truck."))
        #expect(!OfflineVision.matches("package", label: "A truck with a box."))
        #expect(OfflineVision.matches("package", label: "A box."))
        #expect(OfflineVision.matches("the magnifying glass icon", label: "Search symbol."))
        #expect(OfflineVision.matches("magnifier", label: "A magnifying glass."))
        #expect(OfflineVision.matches("lock", label: "A blue padlock."))
        #expect(!OfflineVision.matches("lock", label: "A blue key."))
        #expect(!OfflineVision.matches("lock", label: "A clock."))
        #expect(!OfflineVision.matches("camera", label: "Maybe a camera."))
        #expect(!OfflineVision.matches("blue circle", label: "red circle"))
        #expect(!OfflineVision.matches("circle", label: "not a circle"))
        #expect(!OfflineVision.matches("icon", label: "an icon"))
    }

    @Test("Refine a partial outline only when the crop isolates a mark on a plain background")
    func outline() throws {
        let chart = try image()
        let partial = CGRect(x: 0.155, y: 0.144, width: 0.143, height: 0.381)
        let detail = try #require(VisionDetail(chart, around: partial))
        let region = try #require(try detail.outline())
        let frame = region.applying(CGAffineTransform(scaleX: 512, y: 320))
        #expect(frame.integral == CGRect(x: 48, y: 56, width: 112, height: 112))
        for area in [
            CGRect(x: 0.15, y: 0.26, width: 0.08, height: 0.12),
            CGRect(x: 0.76, y: 0.1, width: 0.1, height: 0.1),
            CGRect(x: 0.08, y: 0.15, width: 0.52, height: 0.4)
        ] {
            let ambiguous = try #require(try VisionDetail(image(duplicate: true), around: area))
            #expect(try ambiguous.outline() == nil)
        }
    }

    @Test(
        "Resume both image downloads, reopen the model and remove only those files",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_VISION_RESUME"] == "1")
    )
    func resume() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VETRO_VISION_TEST"])
        let source = VisionFiles(folder: URL(filePath: path))
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let model = OfflineVision(folder: folder)
        let other = folder.appending(path: "other")
        try Data("keep".utf8).write(to: other)
        for file in [source.language, source.encoder] {
            let temp = folder.appending(path: file.partial.lastPathComponent)
            try files.copyItem(at: file.file, to: temp)
            let copy = try FileHandle(forWritingTo: temp)
            try copy.truncate(atOffset: UInt64(file.version.bytes - 1_048_576))
            try copy.close()
        }
        #expect(model.files.saved == model.files.bytes - 2_097_152)
        let updates = Mutex<[Int]>([])
        try await model.install { value in updates.withLock { $0.append(value) } }
        let history = updates.withLock { $0 }
        #expect(history == history.sorted() && history.first == 99 && history.last == 100)
        #expect(model.files.installed)
        await model.shutdown()
        let restarted = OfflineVision(folder: folder)
        try await restarted.prepare()
        try await restarted.remove()
        #expect(!model.files.installed && model.files.saved == 0)
        #expect(try files.contentsOfDirectory(atPath: folder.path) == ["other"])
    }

    @Test("Invalid image sizes and excessive prompts are refused before loading the model")
    func boundaries() async throws {
        let model = OfflineVision(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let sample = try image()
        let small = try image(width: 8)
        await #expect(throws: ModelError.tooLong) {
            try await model.answer(sample, question: String(repeating: "a", count: 513)) { _ in true }
        }
        await #expect(throws: ModelError.tooLong) { try await model.answer(small, question: "") { _ in true } }
        await model.shutdown()
        await #expect(throws: CancellationError.self) { try await model.prepare() }
        await #expect(throws: CancellationError.self) {
            try await model.answer(sample, question: "Describe") { _ in true }
        }
    }

    @Test(
        "The local image model answers, locates and stops streaming on demand",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_VISION_TEST"] != nil)
    )
    @MainActor
    func diagram() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VETRO_VISION_TEST"])
        let model = OfflineVision(folder: URL(filePath: path))
        let sample = try image()
        var answer = ""
        try await model.answer(sample, question: "What color is the circle?") { text in
            answer = text
            return true
        }
        print("Diagram answer: \(answer)")
        #expect(answer.lowercased().contains("blue"))
        let frame = try await model.locate("blue circle", in: sample)
        print("Diagram region: \(String(describing: frame))")
        #expect(frame?.contains(CGPoint(x: 0.20, y: 0.35)) == true)
        #expect(frame?.contains(CGPoint(x: 0.72, y: 0.69)) == false)
        let other = try await model.locate("red square", in: sample)
        #expect(other?.contains(CGPoint(x: 0.72, y: 0.69)) == true)
        for missing in ["green triangle", "yellow bicycle", "delete button", "green circle"] {
            let target = try await model.locate(missing, in: sample)
            #expect(target == nil, "Unexpected location for \(missing)")
        }
        let two = try image(duplicate: true)
        #expect(try await model.locate("blue circle", in: two) == nil)
        await #expect(throws: CancellationError.self) {
            try await model.answer(sample, question: "Describe the picture.") { _ in false }
        }
        await model.shutdown()
    }
}
