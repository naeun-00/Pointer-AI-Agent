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

    func testParsesCurvesAndClose() {
        let c = SVGPath.parse("M1 1 C2 2 3 3 4 4 Z")
        XCTAssertEqual(c.last, .close)
    }

    func testGoggleBendsAndStaysInsideTheBody() {
        let pts = CharacterGeometry.visorOutline()
        let xs = pts.map(\.0), ys = pts.map(\.1)
        // The middle sits lower than the ends: the band wraps the round body.
        XCTAssertGreaterThan(CharacterGeometry.visorCenterY(0), CharacterGeometry.visorCenterY(1))
        // Every goggle point is inside the body's superellipse.
        let b = CharacterGeometry.bodyRadius, c = CharacterGeometry.bodyCenter, n = CharacterGeometry.bodyExponent
        for (x, y) in pts {
            let v = pow(abs((x - c.x) / b.x), n) + pow(abs((y - c.y) / b.y), n)
            XCTAssertLessThan(v, 1, "goggle point (\(x), \(y)) is outside the body")
        }
        // The pupils sit inside the goggle, apart from each other, tilted with the curve.
        let p = CharacterGeometry.pupils
        XCTAssertEqual(p.count, 2)
        XCTAssertGreaterThan(p[0].cx - p[0].w / 2, xs.min()!)
        XCTAssertLessThan(p[1].cx + p[1].w / 2, xs.max()!)
        XCTAssertLessThan(p[0].cx + p[0].w / 2, p[1].cx - p[1].w / 2)
        XCTAssertGreaterThan(p[0].cy - p[0].h / 2, ys.min()!)
        XCTAssertEqual(p[0].angle, -p[1].angle, accuracy: 1e-9)
        XCTAssertGreaterThan(p[0].angle, 0)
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
