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

    /// The white goggle: a dome across the face, round on top and gently bowed underneath,
    /// with softly rounded ends (as if the lens wraps the round body).
    public static let visor = (cx: 111.0, halfWidth: 45.0, top: 25.0, bow: 4.0, baseY: 73.0, exponent: 2.4)
    /// Height of the goggle's middle, between its top and bottom edges at the center.
    /// Halfway between the goggle's top and bottom edges at `u` (−1…1 across its width),
    /// so the pupils sit in the vertical middle of the white where they are.
    public static func visorMidY(at u: Double) -> Double {
        let v = visor
        let k = pow(max(0, 1 - pow(abs(u), v.exponent)), 1 / v.exponent)
        let top = v.baseY - v.top * k, bottom = v.baseY + v.bow * (1 - u * u)
        return (top + bottom) / 2
    }
    public static var visorMidY: Double { visor.baseY - visor.top / 2 + visor.bow / 2 }

    /// Closed outline of the goggle. The raw dome has two sharp corners where the round top
    /// meets the bowed bottom; smoothing the evenly resampled outline rounds them off.
    public static func visorOutline(steps: Int = 60, cornerRadius: Double = 4) -> [(Double, Double)] {
        let v = visor
        var raw: [(Double, Double)] = []
        for i in 0...steps {
            let u = -1 + 2 * Double(i) / Double(steps)
            let k = pow(max(0, 1 - pow(abs(u), v.exponent)), 1 / v.exponent)
            raw.append((v.cx + u * v.halfWidth, v.baseY - v.top * k))
        }
        for i in 1..<steps {
            let u = 1 - 2 * Double(i) / Double(steps)
            raw.append((v.cx + u * v.halfWidth, v.baseY + v.bow * (1 - u * u)))
        }
        // Resample at an even spacing.
        var lengths: [Double] = [], total = 0.0
        for i in 0..<raw.count {
            let a = raw[i], b = raw[(i + 1) % raw.count]
            let d = ((b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1)).squareRoot()
            lengths.append(d); total += d
        }
        let count = Int(total / 0.5)
        var even: [(Double, Double)] = []
        var seg = 0, acc = 0.0
        for j in 0..<count {
            let target = Double(j) * total / Double(count)
            while acc + lengths[seg] < target { acc += lengths[seg]; seg += 1 }
            let a = raw[seg], b = raw[(seg + 1) % raw.count]
            let f = lengths[seg] > 0 ? (target - acc) / lengths[seg] : 0
            even.append((a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f))
        }
        // Gaussian smoothing along the outline.
        let sigma = cornerRadius / (total / Double(count))
        let reach = Int(3 * sigma)
        var weights: [Double] = []
        for i in -reach...reach { weights.append(exp(-Double(i * i) / (2 * sigma * sigma))) }
        let wsum = weights.reduce(0, +)
        var out: [(Double, Double)] = []
        for j in 0..<count {
            var x = 0.0, y = 0.0
            for i in -reach...reach {
                let q = even[((j + i) % count + count) % count]
                let w = weights[i + reach]
                x += w * q.0; y += w * q.1
            }
            out.append((x / wsum, y / wsum))
        }
        return out
    }

    /// The two pupils: rounded on every side (superellipses), close together under the dome,
    /// each tipped very slightly with the lens (center, size, roundness, tilt in radians).
    public static let pupils: [(cx: Double, cy: Double, w: Double, h: Double, n: Double, angle: Double)] = [-1.0, 1.0].map { side in
        (cx: visor.cx + 0.4 * side * visor.halfWidth, cy: visorMidY(at: 0.4), w: 20.0, h: 14.0, n: 3.0, angle: -side * 0.06)
    }

    /// Outline points of one pupil.
    public static func pupilOutline(_ index: Int, steps: Int = 60) -> [(Double, Double)] {
        let e = pupils[index]
        let ca = cos(e.angle), sa = sin(e.angle)
        return (0..<steps).map { i in
            let t = 2 * Double.pi * Double(i) / Double(steps)
            let c = cos(t), s = sin(t)
            let px = e.w / 2 * copysign(pow(abs(c), 2 / e.n), c)
            let py = e.h / 2 * copysign(pow(abs(s), 2 / e.n), s)
            return (e.cx + px * ca - py * sa, e.cy + px * sa + py * ca)
        }
    }

    /// "Exploring" eyes: one row of five rounded bars across the goggle, like a sound meter.
    /// Dots at the ends, tallest in the middle, and a wave of heights flows left to right.
    /// Returns each bar's x offset from the goggle center and its height; `t` is in seconds.
    public static func meterBars(t: Double) -> [(dx: Double, h: Double)] {
        let count = 5
        let pitch = meterBarWidth + 5.6
        var out: [(dx: Double, h: Double)] = []
        for i in 0..<count {
            let u: Double = (Double(i) - 2.0) / 2.0
            let envelope: Double = 5.0 + 13.0 * pow(1.0 - u * u, 0.6)
            let wave: Double = 0.5 + 0.5 * sin(2.0 * Double.pi * t - Double(i) * 1.1)
            let h: Double = max(meterBarWidth, envelope * (0.35 + 0.65 * wave))
            out.append((dx: (Double(i) - 2.0) * pitch, h: h))
        }
        return out
    }
    public static let meterBarWidth = 5.0
    /// Height of the meter row's middle.
    public static let meterY = 63.0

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
