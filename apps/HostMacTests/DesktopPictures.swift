import AppKit
import SwiftUI
import Testing

@MainActor
enum DesktopPictures {
    private static var drawnTicket: CGImage?
    private static var drawnChart: CGImage?

    static func ticket() throws -> CGImage {
        if let drawnTicket { return drawnTicket }
        let image = try draw(VStack(alignment: .leading, spacing: 22) {
            Text("Train to Bristol")
            Text("Platform 6")
            Text("Departure 10:15")
        }.font(.system(size: 36)).foregroundStyle(.black).padding(52).background(.white))
        drawnTicket = image
        return image
    }

    static func chart() throws -> CGImage {
        if let drawnChart { return drawnChart }
        let image = try draw(VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 80) {
                Circle().fill(.blue).frame(width: 44, height: 44)
                Rectangle().fill(.orange).frame(width: 54, height: 54)
            }
            Rectangle().fill(.red).frame(width: 260, height: 20)
            Rectangle().fill(.red).frame(width: 128, height: 20)
            Circle().stroke(.blue, lineWidth: 4).frame(width: 44, height: 44)
        }.padding(30).background(.white))
        drawnChart = image
        return image
    }

    private static func draw(_ view: some View) throws -> CGImage {
        try #require(NSBitmapImageRep(data: hostPNG(of: view, in: .aqua))?.cgImage)
    }
}
