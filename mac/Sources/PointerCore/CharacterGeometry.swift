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

    /// The white goggle mask.
    public static let visor = "M66 70 C66 58 77 53 92 53 C101 53 106 55 109 58 C113 55 118 53 128 53 C144 53 155 60 155 71 C155 82 146 87 132 87 C122 87 115 85 110 81 C105 85 99 86 89 86 C75 86 66 81 66 70 Z"
    /// The two dark slits inside the mask.
    public static let leftSlit = "M80 70.5 C80 67.5 85 66 92 65.5 C100 65 104 66.5 104 69.5 C104 72.5 100 73.5 92 73.5 C85 73.5 80 73 80 70.5 Z"
    public static let rightSlit = "M117 71 C117 68 121 66.5 128 66.5 C136 66.5 141 69 141 72 C141 74.5 136 75 128 75 C121 75 117 73.5 117 71 Z"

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
