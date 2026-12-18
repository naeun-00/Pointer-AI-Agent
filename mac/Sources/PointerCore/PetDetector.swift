import Foundation

/// Notices when the cursor circles around the character, like a hand stroking it.
/// Feed it cursor positions relative to the character's center; it reports a pet when the cursor
/// has swept enough angle around the center, close to the character, within a short time.
public final class PetDetector {
    /// How far from the center still counts as touching the character.
    public let reach: Double
    /// Closer than this the angle is too jumpy to measure.
    public let minRadius: Double
    /// Total angle (in turns) the cursor must sweep around the center.
    public let turnsNeeded: Double
    /// Time window for that sweep.
    public let window: TimeInterval

    private var lastAngle: Double?
    private var swept: [(t: TimeInterval, delta: Double)] = []
    private var lastPet: TimeInterval = -.infinity

    public init(reach: Double, minRadius: Double, turnsNeeded: Double = 1.0, window: TimeInterval = 2.5) {
        self.reach = reach
        self.minRadius = minRadius
        self.turnsNeeded = turnsNeeded
        self.window = window
    }

    /// `dx`, `dy`: cursor position minus the character center. Returns true once per stroke
    /// (and again every 0.8 s while the stroking goes on).
    public func move(dx: Double, dy: Double, t: TimeInterval) -> Bool {
        let r = (dx * dx + dy * dy).squareRoot()
        guard r <= reach else {
            reset()
            return false
        }
        guard r >= minRadius else {
            lastAngle = nil
            return false
        }
        let a = atan2(dy, dx)
        if let prev = lastAngle {
            var d = a - prev
            if d > Double.pi { d -= 2 * Double.pi }
            if d < -Double.pi { d += 2 * Double.pi }
            swept.append((t, abs(d)))
        }
        lastAngle = a
        swept.removeAll { t - $0.t > window }
        let total = swept.reduce(0) { $0 + $1.delta } / (2 * Double.pi)
        if total >= turnsNeeded, t - lastPet >= 0.8 {
            lastPet = t
            swept.removeAll()
            return true
        }
        return false
    }

    public func reset() {
        lastAngle = nil
        swept.removeAll()
    }
}
