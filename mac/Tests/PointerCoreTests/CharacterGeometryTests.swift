import XCTest
@testable import PointerCore

final class CharacterGeometryTests: XCTestCase {
    func testParsesAbsoluteCommands() {
        let c = SVGPath.parse("M1 2 L3,4 C5 6 7 8 9 10 Z")
        XCTAssertEqual(c, [.move(1, 2), .line(3, 4), .curve(5, 6, 7, 8, 9, 10), .close])
    }

    func testParsesNegativeNumbersWithoutSpaces() {
        XCTAssertEqual(SVGPath.parse("M-1-2L3.5-4"), [.move(-1, -2), .line(3.5, -4)])
    }

    func testCharacterPathsParseAndClose() {
        for d in [CharacterGeometry.visor] {
            let c = SVGPath.parse(d)
            XCTAssertGreaterThan(c.count, 3)
            XCTAssertEqual(c.last, .close)
            if case .move = c.first {} else { XCTFail("path must start with a move") }
        }
    }

    func testPupilsSitInsideVisorAndVisorInsideBody() {
        func xs(_ d: String) -> [Double] {
            SVGPath.parse(d).flatMap { cmd -> [Double] in
                switch cmd {
                case let .move(x, _), let .line(x, _): return [x]
                case let .curve(_, _, _, _, x, _): return [x]
                case .close: return []
                }
            }
        }
        let visor = xs(CharacterGeometry.visor)
        let p = CharacterGeometry.pupils
        XCTAssertEqual(p.count, 2)
        XCTAssertGreaterThan(p[0].cx - p[0].w / 2, visor.min()!)
        XCTAssertLessThan(p[1].cx + p[1].w / 2, visor.max()!)
        XCTAssertLessThan(p[0].cx + p[0].w / 2, p[1].cx - p[1].w / 2) // two separate eyes
        XCTAssertTrue(p.allSatisfy { $0.r * 2 <= $0.h })
        let box = CharacterGeometry.bodyBox
        XCTAssertGreaterThan(visor.min()!, box.x)
        XCTAssertLessThan(visor.max()!, box.x + box.w)
    }

    func testMeterBarsStayInsideTheVisor() {
        for k in 0..<50 {
            let bars = CharacterGeometry.meterBars(t: Double(k) * 0.05)
            XCTAssertEqual(bars.count, 5)
            XCTAssertTrue(bars.allSatisfy { $0.h > 0 && $0.h <= 34 })
            XCTAssertEqual(bars.first!.dx, -bars.last!.dx, accuracy: 1e-9)
        }
        // The middle bars move; the end dots stay.
        let a = CharacterGeometry.meterBars(t: 0), b = CharacterGeometry.meterBars(t: 0.2)
        XCTAssertNotEqual(a[2].h, b[2].h, accuracy: 1e-3)
        XCTAssertEqual(a[0].h, b[0].h, accuracy: 1e-9)
    }

    func testBodyOutlineFillsItsBox() {
        let pts = CharacterGeometry.bodyOutline()
        let box = CharacterGeometry.bodyBox
        XCTAssertEqual(pts.map(\.0).min()!, box.x, accuracy: 0.01)
        XCTAssertEqual(pts.map(\.0).max()!, box.x + box.w, accuracy: 0.01)
        XCTAssertEqual(pts.map(\.1).min()!, box.y, accuracy: 0.5)
        XCTAssertEqual(pts.map(\.1).max()!, box.y + box.h, accuracy: 0.5)
    }

    func testLoadingDotsFormATriangleThatTurns() {
        let a = CharacterGeometry.loadingDots(t: 0)
        XCTAssertEqual(a.count, 3)
        XCTAssertEqual(a[0].dx, 0, accuracy: 1e-9) // first dot straight up
        XCTAssertLessThan(a[0].dy, 0)
        let b = CharacterGeometry.loadingDots(t: 1) // one full turn later: same place
        for (p, q) in zip(a, b) {
            XCTAssertEqual(p.dx, q.dx, accuracy: 1e-9)
            XCTAssertEqual(p.dy, q.dy, accuracy: 1e-9)
        }
        let c = CharacterGeometry.loadingDots(t: 0.25)
        XCTAssertNotEqual(c[0].dx, a[0].dx, accuracy: 1e-3)
        XCTAssertTrue(a.allSatisfy { $0.r > 0 })
    }
}
