import XCTest
@testable import PointerCore

final class PetDetectorTests: XCTestCase {
    private func circle(_ d: PetDetector, radius: Double, turns: Double, seconds: Double, start: Double = 0) -> Bool {
        let steps = 120
        var fired = false
        for i in 0...steps {
            let f = Double(i) / Double(steps)
            let a = 2 * Double.pi * turns * f
            if d.move(dx: radius * cos(a), dy: radius * sin(a), t: start + seconds * f) { fired = true }
        }
        return fired
    }

    func testCirclingAroundTheCharacterIsAPet() {
        let d = PetDetector(reach: 100, minRadius: 10)
        XCTAssertTrue(circle(d, radius: 60, turns: 1.3, seconds: 1.5))
    }

    func testSmallAnglesAreNotEnough() {
        let d = PetDetector(reach: 100, minRadius: 10)
        XCTAssertFalse(circle(d, radius: 60, turns: 0.5, seconds: 1))
    }

    func testCirclingTooFarAwayIsIgnored() {
        let d = PetDetector(reach: 100, minRadius: 10)
        XCTAssertFalse(circle(d, radius: 150, turns: 2, seconds: 1.5))
    }

    func testVerySlowCirclingIsIgnored() {
        let d = PetDetector(reach: 100, minRadius: 10, window: 2.5)
        XCTAssertFalse(circle(d, radius: 60, turns: 1.2, seconds: 10))
    }

    func testPassingStraightThroughIsNotAPet() {
        let d = PetDetector(reach: 100, minRadius: 10)
        var fired = false
        for i in 0...60 {
            let x = -90 + Double(i) * 3
            if d.move(dx: x, dy: 20, t: Double(i) * 0.02) { fired = true }
        }
        XCTAssertFalse(fired)
    }

    func testRubbingBackAndForthAlongTheEdgeCounts() {
        let d = PetDetector(reach: 100, minRadius: 10)
        var fired = false
        var t = 0.0
        for _ in 0..<4 {
            for i in 0...30 { // sweep a half turn one way and back
                let a = Double.pi * Double(i) / 30
                if d.move(dx: 60 * cos(a), dy: 60 * sin(a), t: t) { fired = true }
                t += 0.01
            }
            for i in (0...30).reversed() {
                let a = Double.pi * Double(i) / 30
                if d.move(dx: 60 * cos(a), dy: 60 * sin(a), t: t) { fired = true }
                t += 0.01
            }
        }
        XCTAssertTrue(fired)
    }
}
