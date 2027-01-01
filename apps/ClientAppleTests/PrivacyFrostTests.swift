import Foundation
import Testing
@testable import VetroClient

@Suite("The cover is a frost of a few colors")
struct PrivacyFrostTests {
    @Test("Each strength and zoom stays inside its limit [control:privacy-frost-cells]")
    func cellsStayInsideTheLimit() {
        #expect(frostCells(.soft, zoom: 1) == 24)
        #expect(frostCells(.soft, zoom: 1.5) == 16)
        #expect(frostCells(.soft, zoom: 2) == 12)
        #expect(frostCells(.soft, zoom: 3) == 8)
        #expect(frostCells(.soft, zoom: 8) == 8)
        #expect(frostCells(.strong, zoom: 1) == 8)
        #expect(frostCells(.strong, zoom: 8) == 8)
        for zoom in stride(from: 1.0, through: 8, by: 0.05) {
            #expect(frostCells(.plain, zoom: zoom) == nil)
            let soft = frostCells(.soft, zoom: zoom) ?? .max
            #expect((8 ... 24).contains(soft))
            #expect(zoom < 3 || soft == 8)
        }
    }

    @Test(
        "A zoom that is no real number gives the strong frost [control:privacy-frost-odd-zoom]",
        arguments: [0, -1, Double.nan, .infinity, -.infinity]
    )
    func strangeZoomIsStrong(zoom: Double) {
        #expect(frostCells(.soft, zoom: zoom) == 8)
    }

    @Test("Two screens with the same averages give the same frost [control:privacy-frost-averages]")
    func onlyTheAveragesStay() throws {
        let checks = (0 ..< 64).flatMap { index -> [UInt8] in
            (index + index / 8).isMultiple(of: 2) ? [255, 255, 255, 255] : [0, 0, 0, 255]
        }
        let lines = (0 ..< 64).flatMap { index -> [UInt8] in
            index.isMultiple(of: 2) ? [255, 255, 255, 255] : [0, 0, 0, 255]
        }
        let first = try #require(FrostCells(averaging: checks, width: 8, height: 8, columns: 2, rows: 2))
        let second = try #require(FrostCells(averaging: lines, width: 8, height: 8, columns: 2, rows: 2))
        #expect(first == second)
        #expect(first.colors.count == 4)
        #expect(first.colors.allSatisfy { abs($0.x - 0.5) < 0.001 && $0.x == $0.y && $0.y == $0.z })
    }

    @Test("A cell takes only the points of its own place [control:privacy-frost-place]")
    func cellsKeepTheirPlace() throws {
        let halves = (0 ..< 16).flatMap { index -> [UInt8] in index % 4 < 2 ? [255, 0, 0, 255] : [0, 0, 255, 255] }
        let cells = try #require(FrostCells(averaging: halves, width: 4, height: 4, columns: 2, rows: 1))
        #expect(cells.colors == [SIMD3(1, 0, 0), SIMD3(0, 0, 1)])
    }

    @Test("Sizes that do not fit give no frost [control:privacy-frost-sizes]")
    func wrongSizesGiveNothing() {
        #expect(FrostCells(averaging: [], width: 0, height: 0, columns: 1, rows: 1) == nil)
        #expect(FrostCells(averaging: [1, 2, 3], width: 1, height: 1, columns: 1, rows: 1) == nil)
        #expect(FrostCells(averaging: [1, 2, 3, 4], width: 1, height: 1, columns: 2, rows: 1) == nil)
    }

    @Test("The enlarged frost adds no edge and stays between the colors of its cells [control:privacy-frost-smooth]")
    func enlargedFrostIsSmooth() throws {
        let cells = FrostCells(columns: 3, rows: 1, colors: [SIMD3(0, 0, 0), SIMD3(1, 1, 1), SIMD3(0, 0, 0)])
        let picture = cells.enlarged(by: 8)
        #expect(picture.width == 24)
        #expect(picture.height == 8)
        #expect(picture.pixels.count == 24 * 8 * 4)
        let row = stride(from: 0, to: 24 * 4, by: 4).map { Int(picture.pixels[$0]) }
        #expect(zip(row, row.dropFirst()).allSatisfy { abs($0 - $1) < 24 })
        #expect(try #require(row.max()) < 200)
        #expect(row == row.reversed())
        let flat = FrostCells(columns: 2, rows: 2, colors: Array(repeating: SIMD3(0.2, 0.4, 0.6), count: 4))
        let points = flat.enlarged(by: 4).pixels
        #expect(stride(from: 0, to: points.count, by: 4).allSatisfy {
            points[$0] == 51 && points[$0 + 1] == 102 && points[$0 + 2] == 153 && points[$0 + 3] == 255
        })
    }
}
