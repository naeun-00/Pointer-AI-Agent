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

    func testGoggleIsADomeInsideTheBody() {
        let pts = CharacterGeometry.visorOutline()
        let xs = pts.map(\.0), ys = pts.map(\.1)
        // Every goggle point is inside the body's superellipse.
        let b = CharacterGeometry.bodyRadius, c = CharacterGeometry.bodyCenter, n = CharacterGeometry.bodyExponent
        for (x, y) in pts {
            let v = pow(abs((x - c.x) / b.x), n) + pow(abs((y - c.y) / b.y), n)
            XCTAssertLessThan(v, 1, "goggle point (\(x), \(y)) is outside the body")
        }
        // Dome: the top at the middle is far higher than near the ends; the bottom only bows a little.
        func edge(_ x: Double, top: Bool) -> Double {
            let near = pts.filter { abs($0.0 - x) < 1.5 }.map(\.1)
            return top ? near.min()! : near.max()!
        }
        let v = CharacterGeometry.visor
        XCTAssertLessThan(edge(v.cx, top: true) + 6, edge(v.cx + v.halfWidth * 0.85, top: true))
        XCTAssertLessThan(edge(v.cx + v.halfWidth * 0.85, top: false), edge(v.cx, top: false))
        XCTAssertLessThan(edge(v.cx, top: false) - edge(v.cx + v.halfWidth * 0.85, top: false), 5)
        // The ends are rounded, not pointed: no point sticks out past the raw width.
        XCTAssertLessThan(xs.max()!, v.cx + v.halfWidth)
        XCTAssertGreaterThan(xs.min()!, v.cx - v.halfWidth)
        // The pupils sit inside the goggle, apart from each other, tipped symmetrically.
        let p = CharacterGeometry.pupils
        XCTAssertEqual(p.count, 2)
        XCTAssertLessThan(p[0].cx + p[0].w / 2, p[1].cx - p[1].w / 2)
        for i in 0..<2 {
            for (x, y) in CharacterGeometry.pupilOutline(i) {
                XCTAssertGreaterThan(y, edge(x, top: true))
                XCTAssertLessThan(y, edge(x, top: false))
            }
        }
        XCTAssertGreaterThan(ys.max()!, p[0].cy + p[0].h / 2)
        XCTAssertEqual(p[0].angle, -p[1].angle, accuracy: 1e-9)
        // Vertically centered in the white at their position.
        let u = (p[0].cx - CharacterGeometry.visor.cx) / CharacterGeometry.visor.halfWidth
        XCTAssertEqual(p[0].cy, (edge(p[0].cx, top: true) + edge(p[0].cx, top: false)) / 2, accuracy: 1.5)
        XCTAssertEqual(p[0].cy, CharacterGeometry.visorMidY(at: u), accuracy: 1e-9)
        XCTAssertGreaterThan(p[0].angle, 0)
    }

    func testMeterIsOneRowWhoseWaveFlows() {
        let v = CharacterGeometry.visor
        for k in 0..<50 {
            let bars = CharacterGeometry.meterBars(t: Double(k) * 0.05)
            XCTAssertEqual(bars.count, 5)
            XCTAssertEqual(bars.first!.dx, -bars.last!.dx, accuracy: 1e-9)
            // Inside the goggle: within its width and its height at the middle.
            XCTAssertLessThan(bars.last!.dx + CharacterGeometry.meterBarWidth, v.halfWidth * 0.6)
            XCTAssertTrue(bars.allSatisfy { $0.h >= CharacterGeometry.meterBarWidth && $0.h <= 18 })
        }
        // The wave moves.
        let a = CharacterGeometry.meterBars(t: 0), b = CharacterGeometry.meterBars(t: 0.2)
        XCTAssertNotEqual(a[2].h, b[2].h, accuracy: 1e-3)
        // Repeats every second.
        let c = CharacterGeometry.meterBars(t: 1)
        for (p, q) in zip(a, c) { XCTAssertEqual(p.h, q.h, accuracy: 1e-9) }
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
