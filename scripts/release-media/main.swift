import CoreGraphics
import Foundation

func makeStills(shelf: ScreenShelf, output: URL) throws {
    let stills = Stills(shelf: shelf)
    for (index, picture) in try stills.gallery().enumerated() {
        try save(picture, to: output.appending(path: "gallery-\(index + 1).png"))
    }
    try save(stills.social(), to: output.appending(path: "social-card.png"))
}

func makeStorePictures(shelf: ScreenShelf, texts: URL, output: URL) throws {
    let pictures = try StorePictures(shelf: shelf, words: StoreWords(file: texts))
    let language = texts.deletingPathExtension().lastPathComponent
    for size in StoreSize.allCases {
        let folder = output.appending(path: "store/\(language)/\(size.rawValue)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, picture) in size.pictures.enumerated() {
            let file = folder.appending(path: "\(index + 1)-\(picture.name).png")
            try saveWithNoAlpha(pictures.draw(picture, in: size), to: file)
        }
    }
}

func makeClip(_ shape: ClipShape, _ look: Look, shelf: ScreenShelf, output: URL) throws {
    let clip = try Clip(shape: shape, look: look, screens: ClipScreens(shelf: shelf, shape: shape, look: look))
    let name = "\(shape.rawValue)-\(look.rawValue)"
    let frame = { (index: Int) in
        try Stage.image(size: shape.size, look: look) { stage in
            try clip.draw(at: Double(index) / Double(Clip.framesPerSecond), on: stage)
        }
    }
    try save(frame(0), to: output.appending(path: "clip-\(name).png"))
    let movie = Movie(
        file: output.appending(path: "clip-\(name).mp4"),
        size: shape.size,
        framesPerSecond: Clip.framesPerSecond,
        quality: 23
    )
    try movie.write(frames: Int(Clip.seconds) * Clip.framesPerSecond, draw: frame)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 3 else {
    let usage = "usage: release-media <screens> <output> <stills|shape-look|file with the store texts>\n"
    FileHandle.standardError.write(Data(usage.utf8))
    exit(2)
}

let part = arguments[2]
let shelf = ScreenShelf(root: URL(filePath: arguments[0], directoryHint: .isDirectory))
let output = URL(filePath: arguments[1], directoryHint: .isDirectory)
let names = part.split(separator: "-").map(String.init)

do {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    if part == "stills" {
        try makeStills(shelf: shelf, output: output)
    } else if part.hasSuffix(".json") {
        try makeStorePictures(shelf: shelf, texts: URL(filePath: part), output: output)
    } else if let shape = names.first.flatMap(ClipShape.init), let look = names.last.flatMap(Look.init) {
        try makeClip(shape, look, shelf: shelf, output: output)
    } else {
        throw MediaError(description: "unknown part \(part)")
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
