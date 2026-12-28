import Foundation
import XCTest
@testable import YapCore

/// What the built-in films may do to a colour, whatever their numbers are: greys stay greys, a face stays a
/// face, and light goes to paper and not to neon. Asked of the table as it is drawn, between its points too.
final class YapFilmEmulsionTests: XCTestCase {
    private typealias RGB = (r: Float, g: Float, b: Float)
    private typealias LCH = (l: Float, c: Float, h: Float)

    private static let films = YapBuiltInFilmStock.all.map { (stock: $0, lut: $0.lut()) }
    private static var colour: [(stock: YapBuiltInFilmStock, lut: YapCubeLUT)] { films.filter { !$0.stock.isMonochrome } }

    /// As `CIColorCubeWithColorSpace` reads a table: from the eight colours round it.
    private func through(_ lut: YapCubeLUT, _ c: RGB) -> RGB {
        let last = lut.side - 1
        func place(_ x: Float) -> (Int, Float) {
            let at = min(1, max(0, x)) * Float(last), low = min(last - 1, Int(at))
            return (low, at - Float(low))
        }
        let (r, g, b) = (place(c.r), place(c.g), place(c.b))
        var out: [Float] = [0, 0, 0]
        for corner in 0..<8 {
            let (i, j, k) = (corner & 1, (corner >> 1) & 1, corner >> 2)
            let weight = (i == 1 ? r.1 : 1 - r.1) * (j == 1 ? g.1 : 1 - g.1) * (k == 1 ? b.1 : 1 - b.1)
            let start = (r.0 + i + (g.0 + j) * lut.side + (b.0 + k) * lut.side * lut.side) * 3
            for channel in 0..<3 { out[channel] += weight * lut.values[start + channel] }
        }
        return (out[0], out[1], out[2])
    }

    private func lch(_ c: RGB) -> LCH {
        let lab = YapFilmSynthesizer.lab(YapFilmSynthesizer.decode(c.r), YapFilmSynthesizer.decode(c.g), YapFilmSynthesizer.decode(c.b))
        return (lab.l, (lab.a * lab.a + lab.b * lab.b).squareRoot(), atan2f(lab.b, lab.a) * 180 / .pi)
    }

    private func turn(_ a: Float, _ b: Float) -> Float { (a - b + 540).truncatingRemainder(dividingBy: 360) - 180 }
    private func rgb(_ r: Float, _ g: Float, _ b: Float) -> RGB { (r / 255, g / 255, b / 255) }

    func testTheFirstNineAreWhoTheyWere() {
        let all = YapBuiltInFilmStock.all
        XCTAssertEqual(all.map(\.code), [
            "P400", "G200", "800T", "TX400", "HP5", "RVP50", "KR64", "EK100", "S400", "PAPER", "KYOTO", "AMBER", "AG", "500T"
        ])
        for (index, stock) in all.enumerated() {
            let series = index < 9 ? "A1000001" : "A1000002", number = index < 9 ? index + 1 : index - 8
            XCTAssertEqual(stock.id.uuidString, "\(series)-4F11-4A01-9001-" + String(format: "%012d", number))
            XCTAssertTrue((2...5).contains(stock.code.count), stock.code)
        }
        XCTAssertEqual(all.filter(\.isMonochrome).map(\.code), ["TX400", "HP5", "AG"])
    }

    func testGreysRiseAndHaveNoCastToSpeakOf() {
        for (stock, lut) in Self.films {
            var before: Float = -1
            for step in 0...255 {
                let x = Float(step) / 255, out = through(lut, (x, x, x)), seen = lch(out)
                let light = 0.2126 * out.r + 0.7152 * out.g + 0.0722 * out.b
                XCTAssertGreaterThan(light, before, "\(stock.code) at \(step)")
                XCTAssertLessThan(seen.c, 0.024, "\(stock.code) at \(step)")
                before = light
            }
            let black = through(lut, (0, 0, 0)), white = through(lut, (1, 1, 1)), middle = through(lut, (0.461, 0.461, 0.461))
            XCTAssertLessThan(max(black.r, max(black.g, black.b)), 0.045, "\(stock.code): no grey blacks")
            XCTAssertLessThan(lch(black).c, 0.012, "\(stock.code): nor coloured ones")
            XCTAssertGreaterThan(min(white.r, min(white.g, white.b)), 0.90, "\(stock.code): paper, not cardboard")
            XCTAssertGreaterThanOrEqual(white.r, white.b, "\(stock.code): paper is never blue")
            XCTAssertEqual(middle.g, 0.461, accuracy: 0.045, "\(stock.code): choosing a film is not a change of exposure")
        }
    }

    func testBrightLightGoesToPaperAndPaintDoesNot() {
        for (stock, lut) in Self.colour {
            for (name, light) in [("lamp", rgb(255, 236, 200)), ("sky", rgb(214, 236, 255)), ("cheek", rgb(255, 238, 226))] {
                let was = lch(light), now = lch(through(lut, light))
                // The paper's own warmth is allowed for.
                XCTAssertLessThan(now.c, was.c * 0.95 + 0.012, "\(stock.code) \(name)")
                XCTAssertGreaterThan(now.l, was.l - 0.05, "\(stock.code) \(name)")
            }
            // And it is the bleach that does it, not only the curve.
            var unbleached = stock.emulsion
            unbleached.bleach = 0
            let glow = rgb(255, 214, 140)
            let kept = lch(through(YapCubeLUT(side: 17, values: YapFilmSynthesizer(unbleached).table(side: 17))!, glow)).c
            XCTAssertLessThan(lch(through(lut, glow)).c, kept - 0.0008, stock.code)
            let petal = rgb(250, 210, 20)
            XCTAssertGreaterThan(lch(through(lut, petal)).c, lch(petal).c * 0.55, stock.code)
        }
    }

    func testAFaceStaysAFace() {
        let faces: [(String, RGB)] = [
            ("pale", rgb(240, 205, 185)), ("pink", rgb(233, 180, 170)), ("fair", rgb(224, 172, 140)), ("light", rgb(194, 150, 130)),
            ("tan", rgb(198, 134, 104)), ("olive", rgb(160, 126, 86)), ("brown", rgb(141, 85, 60)), ("dark", rgb(115, 82, 68)), ("deep", rgb(92, 58, 44))
        ]
        for (stock, lut) in Self.colour {
            for (name, face) in faces {
                let was = lch(face), now = lch(through(lut, face))
                XCTAssertLessThan(abs(turn(now.h, was.h)), 9, "\(stock.code) \(name) hue")
                XCTAssertTrue((0.75...1.25).contains(now.c / was.c), "\(stock.code) \(name) chroma \(now.c / was.c)")
                XCTAssertLessThan(abs(now.l - was.l), 0.055, "\(stock.code) \(name) light")
            }
        }
    }

    func testRichColoursAreDyeAndNotLight() {
        // Of a grey and a strong red as light as each other, the red comes out darker.
        for (stock, lut) in Self.colour {
            let red = rgb(190, 50, 45), l = lch(red).l
            let grey = YapFilmSynthesizer.encode(l * l * l)
            XCTAssertLessThan(lch(through(lut, red)).l, lch(through(lut, (grey, grey, grey))).l, stock.code)
        }
    }

    func testSilverGelatinSeesLittleRed() throws {
        func light(_ code: String, _ c: RGB) throws -> Float { through(try XCTUnwrap(Self.films.first { $0.stock.code == code }).lut, c).g }
        let lips = rgb(180, 40, 40), sky = rgb(110, 165, 225), face = rgb(224, 172, 140)
        XCTAssertLessThan(try light("AG", lips), try light("TX400", lips))
        XCTAssertGreaterThan(try light("AG", sky), try light("TX400", sky))
        XCTAssertGreaterThan(try light("AG", face), 0.66)
    }

    func testTheTableIsFineEnoughAndTheSameEveryTime() {
        for (stock, lut) in Self.films {
            XCTAssertEqual(stock.lut(), lut, stock.code)
            let fine = stock.lut(side: 33)
            var worst: Float = 0, sum: Float = 0, count: Float = 0
            for r in stride(from: Float(0.03), to: 1, by: 0.121) {
                for g in stride(from: Float(0.03), to: 1, by: 0.121) {
                    for b in stride(from: Float(0.03), to: 1, by: 0.121) {
                        let (one, other) = (through(lut, (r, g, b)), through(fine, (r, g, b)))
                        let off = max(abs(one.r - other.r), max(abs(one.g - other.g), abs(one.b - other.b)))
                        (worst, sum, count) = (max(worst, off), sum + off, count + 1)
                    }
                }
            }
            XCTAssertLessThan(sum / count, 0.006, stock.code)
            XCTAssertLessThan(worst, 0.07, stock.code)
        }
    }

    func testPushingCutsNoHighlightsOff() {
        for (stock, lut) in Self.films {
            for stops in [-2.0, 1.0, 3.0] {
                let grade = stock.makeRecipe(pushPull: stops).grade(lut)
                let table: [Float] = grade.table.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                let next = (1 + 17 + 17 * 17) * 4
                for step in 1..<17 {
                    XCTAssertGreaterThan(table[step * next + 1], table[(step - 1) * next + 1], "\(stock.code) \(stops) at \(step)")
                }
            }
        }
    }

    func testATableIsMadeInTime() {
        let film = YapFilmSynthesizer(YapBuiltInFilmStock.all[0].emulsion)
        _ = film.table(side: 17)
        let took = (0..<9).map { _ -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            _ = film.table(side: 17)
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }.min()!
        #if DEBUG
        XCTAssertLessThan(took, 60, "without the optimizer")
        #else
        XCTAssertLessThan(took, 5)
        #endif
    }
}
