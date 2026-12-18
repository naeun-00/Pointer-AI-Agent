import Foundation

/// One drawing step of a simple SVG path (absolute M, L, C and Z only).
public enum PathCommand: Equatable {
    case move(Double, Double)
    case line(Double, Double)
    case curve(Double, Double, Double, Double, Double, Double) // control 1, control 2, end
    case close
}

public enum SVGPath {
    /// Parses absolute `M x y`, `L x y`, `C x1 y1 x2 y2 x y` and `Z` commands.
    /// Numbers may be separated by spaces or commas; a command letter may repeat implicitly.
    public static func parse(_ d: String) -> [PathCommand] {
        var tokens: [String] = []
        var current = ""
        func flush() { if !current.isEmpty { tokens.append(current); current = "" } }
        for ch in d {
            if "MLCZmlcz".contains(ch) {
                flush(); tokens.append(String(ch))
            } else if ch == " " || ch == "," || ch == "\n" || ch == "\t" {
                flush()
            } else if ch == "-", !current.isEmpty, current.last != "e" {
                flush(); current.append(ch)
            } else {
                current.append(ch)
            }
        }
        flush()

        var out: [PathCommand] = []
        var i = 0
        var cmd: Character = "M"
        func num() -> Double? {
            guard i < tokens.count, let v = Double(tokens[i]) else { return nil }
            i += 1
            return v
        }
        while i < tokens.count {
            if let c = tokens[i].first, tokens[i].count == 1, "MLCZmlcz".contains(c) {
                cmd = Character(c.uppercased())
                i += 1
                if cmd == "Z" { out.append(.close); continue }
            }
            switch cmd {
            case "M":
                guard let x = num(), let y = num() else { return out }
                out.append(.move(x, y))
                cmd = "L" // implicit repeats after M are lines
            case "L":
                guard let x = num(), let y = num() else { return out }
                out.append(.line(x, y))
            case "C":
                guard let a = num(), let b = num(), let c = num(), let d = num(), let e = num(), let f = num() else { return out }
                out.append(.curve(a, b, c, d, e, f))
            default:
                i += 1
            }
        }
        return out
    }
}

/// The character's shapes, in the 214 x 204 design space of the approved mockup.
public enum CharacterGeometry {
    /// The design-space box the body fills: everything is scaled from this.
    public static let bodyCenter = (x: 111.0, y: 92.5)
    public static let bodyRadius = (x: 61.0, y: 65.5)
    public static let bodyExponent = 2.3
    public static var bodyBox: (x: Double, y: Double, w: Double, h: Double) {
        (bodyCenter.x - bodyRadius.x, bodyCenter.y - bodyRadius.y, bodyRadius.x * 2, bodyRadius.y * 2)
    }

    /// The white goggle: one band across the face that bends with the round body, as if seen
    /// slightly from above (ends higher than the middle, a little thinner toward the sides).
    public static let visor = (cx: 111.0, cy: 63.0, halfWidth: 40.0, thickness: 32.0, sag: 7.0, taper: 0.15)

    /// Height of the goggle's center line at `u` (-1 = left end, 1 = right end).
    public static func visorCenterY(_ u: Double) -> Double { visor.cy + visor.sag * (1 - u * u) }
    public static func visorThickness(_ u: Double) -> Double { visor.thickness * (1 - visor.taper * u * u) }
    /// Slope (dy/dx) of the center line at `u`.
    public static func visorSlope(_ u: Double) -> Double { -2 * visor.sag * u / visor.halfWidth }

    /// Closed outline of the goggle: both long edges follow the curve, the ends are round caps.
    public static func visorOutline(steps: Int = 40) -> [(Double, Double)] {
        func point(_ u: Double) -> (Double, Double) { (visor.cx + u * visor.halfWidth, visorCenterY(u)) }
        func normal(_ u: Double) -> (Double, Double) { // points down
            let d = visorSlope(u), l = (d * d + 1).squareRoot()
            return (-d / l, 1 / l)
        }
        var top: [(Double, Double)] = [], bottom: [(Double, Double)] = []
        for i in 0...steps {
            let u = -1 + 2 * Double(i) / Double(steps)
            let p = point(u), n = normal(u), h = visorThickness(u) / 2
            top.append((p.0 - n.0 * h, p.1 - n.1 * h))
            bottom.append((p.0 + n.0 * h, p.1 + n.1 * h))
        }
        func cap(_ u: Double) -> [(Double, Double)] {
            let p = point(u), n = normal(u), h = visorThickness(u) / 2
            let start = u > 0 ? atan2(-n.1, -n.0) : atan2(n.1, n.0)
            return (1..<steps).map { i in
                let a = start + Double.pi * Double(i) / Double(steps)
                return (p.0 + h * cos(a), p.1 + h * sin(a))
            }
        }
        return top + cap(1) + bottom.reversed() + cap(-1)
    }
    /// The two pupils: soft rounded rectangles sitting on the goggle's curve, tilted with it,
    /// the outer sides a little narrower (center, size, corner radius, tilt in radians).
    public static let pupils: [(cx: Double, cy: Double, w: Double, h: Double, r: Double, angle: Double)] = [-1.0, 1.0].map { side in
        let u = 0.53 * side
        return (cx: visor.cx + u * visor.halfWidth, cy: visorCenterY(u), w: 20 * (1 - 0.3 * u * u), h: 13, r: 5.5,
                angle: atan(visorSlope(u)))
    }

    /// "Exploring" eyes: each eye becomes five rounded bars that bounce like a sound meter.
    /// Returns, for each eye, the bars' x offsets from the eye center and their heights, in design units.
    /// `t` is in seconds.
    public static func meterBars(t: Double) -> [(dx: Double, h: Double)] {
        let base: [Double] = [4.2, 12, 16, 12, 4.2] // dot, tall, tallest, tall, dot
        let gap = 5.4
        var out: [(dx: Double, h: Double)] = []
        for i in 0..<5 {
            let phase: Double = Double(i) * 0.9
            let wave: Double = 0.5 + 0.5 * sin(2.0 * Double.pi * 1.6 * t + phase)
            let scale: Double = i == 0 || i == 4 ? 1.0 : 0.55 + 0.45 * wave
            out.append((dx: (Double(i) - 2.0) * gap, h: base[i] * scale))
        }
        return out
    }
    public static let meterBarWidth = 3.8

    /// Superellipse outline of the body, as points (closed).
    public static func bodyOutline(steps: Int = 160) -> [(Double, Double)] {
        let n = bodyExponent
        return (0..<steps).map { i in
            let t = 2 * Double.pi * Double(i) / Double(steps)
            let c = cos(t), s = sin(t)
            let x = bodyCenter.x + bodyRadius.x * copysign(pow(abs(c), 2 / n), c)
            let y = bodyCenter.y + bodyRadius.y * copysign(pow(abs(s), 2 / n), s)
            return (x, y)
        }
    }

    /// Where the three loading dots are, relative to the body center, as fractions of body height.
    /// `t` is in turns (1 = one full rotation); each dot pulses out of phase.
    public static func loadingDots(t: Double, spread: Double = 0.16, size: Double = 0.07) -> [(dx: Double, dy: Double, r: Double)] {
        var out: [(dx: Double, dy: Double, r: Double)] = []
        for i in 0..<3 {
            let phase: Double = Double(i) / 3.0
            let a: Double = -Double.pi / 2.0 + 2.0 * Double.pi * (phase + t)
            let p: Double = 2.0 * Double.pi * (2.0 * t + phase)
            let pulse: Double = 1.0 + 0.3 * sin(p)
            out.append((dx: spread * cos(a), dy: spread * sin(a), r: size * pulse))
        }
        return out
    }
}
