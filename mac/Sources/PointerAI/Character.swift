#if canImport(AppKit)
import AppKit
import Combine
import PointerCore
import SwiftUI

/// What the character is doing right now. Off comes from `Settings.enabled`.
final class CharacterModel: ObservableObject {
    enum Mood: Equatable { case idle, loading, error }

    @Published private(set) var mood: Mood = .idle
    /// True while the user is actively doing something the tracker reads (moving, selecting, typing).
    @Published private(set) var exploring = false
    private var exploringEnd: DispatchWorkItem?
    /// When loading last started or stopped, to run the split / merge morph.
    @Published private(set) var loadingChangedAt = Date.distantPast
    private var errorReset: DispatchWorkItem?
    /// True for a little while after the user "pets" the character by circling the cursor around it.
    @Published private(set) var happy = false
    private var happyEnd: DispatchWorkItem?

    /// How long the body takes to split into dots, or to merge back.
    static let morph: TimeInterval = 0.5

    func setLoading(_ on: Bool) {
        let isLoading = mood == .loading
        guard on != isLoading else { return }
        loadingChangedAt = Date()
        mood = on ? .loading : .idle
        if !on {
            // Re-render once the merge has finished, so the static face replaces the animation.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.morph + 0.15) { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    /// Shows the error face for a few seconds, then goes back to idle.
    func showError() {
        errorReset?.cancel()
        mood = .error
        let work = DispatchWorkItem { [weak self] in
            if self?.mood == .error { self?.mood = .idle }
        }
        errorReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// Called on every tracked input; the meter eyes stay on until 1.2 s of quiet.
    func noteActivity() {
        if !exploring { exploring = true }
        exploringEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.exploring = false }
        exploringEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    /// The cursor stroked the character: smile and wiggle, and keep smiling while the stroking goes on.
    func pet() {
        if !happy { happy = true }
        happyEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.happy = false }
        happyEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    func reset() {
        exploringEnd?.cancel()
        exploring = false
        errorReset?.cancel()
        mood = .idle
        loadingChangedAt = .distantPast
    }
}

// MARK: - shapes

private enum Geo {
    static let box = CharacterGeometry.bodyBox

    /// Maps design space onto a rect whose height is the body height.
    static func transform(in rect: CGRect) -> CGAffineTransform {
        let s = rect.height / box.h
        let w = box.w * s
        return CGAffineTransform(translationX: rect.midX - w / 2, y: rect.minY)
            .scaledBy(x: s, y: s)
            .translatedBy(x: -box.x, y: -box.y)
    }

    static func path(_ commands: [PathCommand]) -> Path {
        var p = Path()
        for c in commands {
            switch c {
            case let .move(x, y): p.move(to: CGPoint(x: x, y: y))
            case let .line(x, y): p.addLine(to: CGPoint(x: x, y: y))
            case let .curve(a, b, c, d, e, f):
                p.addCurve(to: CGPoint(x: e, y: f), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
            case .close: p.closeSubpath()
            }
        }
        return p
    }

    static let body: Path = {
        var p = Path()
        let pts = CharacterGeometry.bodyOutline()
        p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        p.closeSubpath()
        return p
    }()
    static let visor: Path = {
        var p = Path()
        let pts = CharacterGeometry.visorOutline()
        p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        p.closeSubpath()
        return p
    }()

    static func polygon(_ pts: [(Double, Double)]) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        p.closeSubpath()
        return p
    }

    static let slits: Path = {
        var p = Path()
        for i in CharacterGeometry.pupils.indices { p.addPath(polygon(CharacterGeometry.pupilOutline(i))) }
        return p
    }()

    /// Happy eyes: an upward arc (∩) for each pupil, like a closed-eye smile.
    static let smile: Path = {
        var p = Path()
        for e in CharacterGeometry.pupils {
            var one = Path()
            let half = e.w * 0.46
            one.move(to: CGPoint(x: e.cx - half, y: e.cy + 3.5))
            one.addQuadCurve(to: CGPoint(x: e.cx + half, y: e.cy + 3.5), control: CGPoint(x: e.cx, y: e.cy - 9))
            p.addPath(one.applying(CGAffineTransform(translationX: e.cx, y: e.cy).rotated(by: e.angle)
                .translatedBy(x: -e.cx, y: -e.cy)))
        }
        return p
    }()

    /// The soft highlight on the upper left of the body.
    static let sheen: Path = {
        let r = CGRect(x: 82 - 34, y: 48 - 22, width: 68, height: 44)
        return Path(ellipseIn: r).applying(CGAffineTransform(translationX: 82, y: 48)
            .rotated(by: -20 * .pi / 180).translatedBy(x: -82, y: -48))
    }()
    /// Only the upper part of the goggle, for the hairline highlight along its top rim.
    static let visorTopBand = Path(CGRect(x: 40, y: 30, width: 150, height: 30))
}

struct DesignShape: Shape {
    let source: Path
    func path(in rect: CGRect) -> Path { source.applying(Geo.transform(in: rect)) }
}

private let ink = Color(red: 0.04, green: 0.04, blue: 0.045)
private let offBody = Color(red: 0x7E / 255, green: 0x7E / 255, blue: 0x86 / 255) // #7E7E86
private let offVisor = Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE8 / 255) // #E4E4E8

// MARK: - faces

private func hex(_ v: UInt32, _ a: Double = 1) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: a)
}

/// The face's own frame: exactly the body's box, so gradients line up with the body.
private let bodyAspect = CharacterGeometry.bodyBox.w / CharacterGeometry.bodyBox.h

/// Black body with a matte, inflated clay look: broad soft light on the upper left, deeper black
/// toward the lower right, a soft rim light along the edge, a little light bounced up from below,
/// and a soft shadow on the ground (the character floats slightly).
private struct CharacterBody: View {
    var body: some View {
        GeometryReader { g in
            let k = g.size.height / CharacterGeometry.bodyBox.h // design units → points
            let shape = DesignShape(source: Geo.body)
            ZStack {
                Ellipse()
                    .fill(Color.black.opacity(0.18))
                    .frame(width: 92 * k, height: 10 * k)
                    .blur(radius: 3 * k)
                    .offset(y: (171 - CharacterGeometry.bodyCenter.y) * k)
                shape.fill(EllipticalGradient(stops: [
                    .init(color: hex(0x46464E), location: 0), .init(color: hex(0x232328), location: 0.35),
                    .init(color: hex(0x101013), location: 0.7), .init(color: hex(0x040405), location: 1),
                ], center: UnitPoint(x: 0.36, y: 0.28), startRadiusFraction: 0, endRadiusFraction: 0.85))
                ZStack {
                    shape.stroke(Color.black, lineWidth: 22 * k)
                        .offset(x: -6 * k, y: -7 * k).blur(radius: 7 * k).opacity(0.7)
                    shape.stroke(LinearGradient(stops: [
                        .init(color: hex(0xB4B4C0), location: 0), .init(color: hex(0x5A5A64), location: 0.4),
                        .init(color: .clear, location: 0.75),
                    ], startPoint: .topLeading, endPoint: UnitPoint(x: 0.7, y: 1)), lineWidth: 7 * k)
                        .blur(radius: 3 * k).opacity(0.9)
                    shape.stroke(LinearGradient(stops: [
                        .init(color: .clear, location: 0.75), .init(color: hex(0x9A9AA6, 0.55), location: 1),
                    ], startPoint: .top, endPoint: .bottom), lineWidth: 6 * k)
                        .blur(radius: 3 * k)
                    DesignShape(source: Geo.sheen).fill(Color.white.opacity(0.2)).blur(radius: 9 * k)
                }
                .mask(shape)
            }
        }
    }
}

/// The white goggle, seated in the body like a separate lens: a thin seam on the body around it,
/// a narrow rounded rim inside that shades from near-white on top to light gray underneath,
/// and a hairline highlight along the top rim. The middle stays clean white.
private struct Goggle: View {
    var body: some View {
        GeometryReader { g in
            let k = g.size.height / CharacterGeometry.bodyBox.h
            let visor = DesignShape(source: Geo.visor)
            let box = CharacterGeometry.bodyBox
            let top = (48 - box.y) / box.h, bottom = (77 - box.y) / box.h
            ZStack {
                visor.stroke(hex(0x3A3A42), lineWidth: 2 * k)
                    .offset(y: 0.8 * k).blur(radius: 0.55 * k).opacity(0.7)
                    .mask(DesignShape(source: Geo.body))
                visor.fill(Color.white)
                ZStack {
                    visor.stroke(LinearGradient(colors: [hex(0xE9E9EE), hex(0xB9B9C3)],
                                                startPoint: UnitPoint(x: 0.5, y: top), endPoint: UnitPoint(x: 0.5, y: bottom)),
                                 lineWidth: 5.5 * k)
                        .blur(radius: 0.55 * k)
                    visor.stroke(Color.white, lineWidth: 1.4 * k)
                        .offset(y: 2.2 * k).blur(radius: 0.55 * k)
                        .mask(DesignShape(source: Geo.visorTopBand))
                }
                .mask(visor)
            }
        }
    }
}

/// The eyes inside the goggle: rounded pupils, sound-meter bars while exploring, or a smile.
private struct Eyes: View {
    var exploring = false
    var happy = false
    let color: Color

    var body: some View {
        GeometryReader { g in
            let line = g.size.height * 3.8 / CharacterGeometry.bodyBox.h
            ZStack {
                if happy {
                    DesignShape(source: Geo.smile)
                        .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if exploring {
                    TimelineView(.animation) { ctx in
                        MeterEyes(t: ctx.date.timeIntervalSinceReferenceDate).fill(color)
                    }
                    .transition(.opacity)
                } else {
                    DesignShape(source: Geo.slits).fill(color)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: exploring)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: happy)
    }
}

/// The default "on" face: black body, white goggle, black eyes.
private struct IdleFace: View {
    var exploring = false
    var happy = false
    var body: some View {
        ZStack {
            CharacterBody()
            Goggle()
            Eyes(exploring: exploring, happy: happy, color: ink)
        }
        .aspectRatio(bodyAspect, contentMode: .fit)
    }
}

/// One row of bars across the goggle whose heights flow left to right.
private struct MeterEyes: Shape {
    let t: Double
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = CharacterGeometry.meterBarWidth
        let x0 = CharacterGeometry.visor.cx, y = CharacterGeometry.meterY
        for bar in CharacterGeometry.meterBars(t: t) {
            let r = CGRect(x: x0 + bar.dx - w / 2, y: y - bar.h / 2, width: w, height: bar.h)
            p.addRoundedRect(in: r, cornerSize: CGSize(width: w / 2, height: w / 2))
        }
        return p.applying(Geo.transform(in: rect))
    }
}

/// Off: the same character, flat and gray, with no light or shadow. It still smiles when petted.
private struct OffFace: View {
    var happy = false
    var body: some View {
        ZStack {
            DesignShape(source: Geo.body).fill(offBody)
            DesignShape(source: Geo.visor).fill(offVisor)
            Eyes(happy: happy, color: offBody)
        }
        .aspectRatio(bodyAspect, contentMode: .fit)
    }
}

/// A happy little wiggle: squish-and-bounce with a small side-to-side tilt.
private struct HappyWiggle: ViewModifier {
    let active: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                content
                    .rotationEffect(.degrees(4 * sin(t * 2 * .pi * 1.6)), anchor: .bottom)
                    .scaleEffect(x: 1 + 0.03 * sin(t * 2 * .pi * 3.2 + .pi),
                                 y: 1 + 0.04 * sin(t * 2 * .pi * 3.2), anchor: .bottom)
            }
        } else {
            content
        }
    }
}

/// Could not reach the server: white X, red glow from below.
private struct ErrorFace: View {
    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            ZStack {
                CharacterBody()
                DesignShape(source: Geo.body)
                    .fill(RadialGradient(colors: [Color(red: 0.48, green: 0.08, blue: 0.06), .clear],
                                         center: UnitPoint(x: 0.5, y: 0.9), startRadius: 0, endRadius: h * 0.55))
                Path { p in
                    let c = CGPoint(x: g.size.width / 2, y: h * 0.33), d = h * 0.11
                    p.move(to: CGPoint(x: c.x - d, y: c.y - d * 0.75)); p.addLine(to: CGPoint(x: c.x + d, y: c.y + d * 0.75))
                    p.move(to: CGPoint(x: c.x + d, y: c.y - d * 0.75)); p.addLine(to: CGPoint(x: c.x - d, y: c.y + d * 0.75))
                }
                .stroke(Color.white, style: StrokeStyle(lineWidth: max(2, h * 0.055), lineCap: .round))
                .shadow(color: .white.opacity(0.6), radius: 2)
            }
        }
        .aspectRatio(bodyAspect, contentMode: .fit)
    }
}

/// Loading: the body splits into three small dots that spin like a loader, then merges back.
/// Drawn in one Canvas with blur + alpha threshold so the pieces melt into each other.
private struct LoadingLayer: View {
    let changedAt: Date
    let loading: Bool
    let bodyHeight: CGFloat

    var body: some View {
        TimelineView(.animation) { ctx in
            let now = ctx.date
            let raw = min(1, max(0, now.timeIntervalSince(changedAt) / CharacterModel.morph))
            let eased = raw * raw * (3 - 2 * raw)
            let u = loading ? eased : 1 - eased // 0 = body, 1 = dots
            let turns = now.timeIntervalSinceReferenceDate / 1.6 // one turn per 1.6 s
            ZStack {
                Canvas { gc, size in
                    gc.addFilter(.alphaThreshold(min: 0.5, color: ink))
                    gc.addFilter(.blur(radius: bodyHeight * 0.06))
                    gc.drawLayer { l in
                        let rect = CGRect(x: 0, y: (size.height - bodyHeight) / 2, width: size.width, height: bodyHeight)
                        let center = CGPoint(x: rect.midX, y: rect.midY)
                        // Shrinking body.
                        let s = max(0, 1 - u * 1.05)
                        if s > 0.01 {
                            let body = Geo.body.applying(Geo.transform(in: rect))
                                .applying(CGAffineTransform(translationX: center.x, y: center.y)
                                    .scaledBy(x: s, y: s)
                                    .translatedBy(x: -center.x, y: -center.y))
                            l.fill(body, with: .color(.black))
                        }
                        // Dots moving out from the center as they appear.
                        for d in CharacterGeometry.loadingDots(t: loading || u > 0 ? turns : 0) {
                            let r = d.r * bodyHeight * min(1, u * 1.6)
                            guard r > 0.2 else { continue }
                            let x = center.x + d.dx * bodyHeight * u
                            let y = center.y + d.dy * bodyHeight * u
                            l.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.black))
                        }
                    }
                }
                // The full face fades out quickly at the start of the split and back in at the end of the merge.
                IdleFace()
                    .frame(height: bodyHeight)
                    .opacity(max(0, 1 - u * 3))
            }
        }
    }
}

// MARK: - the character

/// The on-screen switch: click to turn Pointer AI on or off.
struct CharacterView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var model: CharacterModel
    let bodyHeight: CGFloat

    var body: some View {
        let on = settings.enabled
        ZStack {
            if !on {
                OffFace(happy: model.happy).frame(height: bodyHeight)
                    .modifier(HappyWiggle(active: model.happy))
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else if model.mood == .error {
                ErrorFace().frame(height: bodyHeight)
                    .transition(.opacity)
            } else if model.mood == .loading || Date().timeIntervalSince(model.loadingChangedAt) < CharacterModel.morph + 0.1 {
                LoadingLayer(changedAt: model.loadingChangedAt, loading: model.mood == .loading, bodyHeight: bodyHeight)
            } else {
                IdleFace(exploring: model.exploring, happy: model.happy).frame(height: bodyHeight)
                    .modifier(HappyWiggle(active: model.happy))
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: bodyHeight * 1.5, height: bodyHeight * 1.5)
        .contentShape(Rectangle())
        .onTapGesture { settings.enabled.toggle() }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: on)
        .animation(.easeInOut(duration: 0.25), value: model.mood)
        .help(on ? "켜짐: 화면에서의 행동을 살펴보고 있어요. 누르면 꺼져요. 커서로 둥글게 쓰다듬어 보세요."
                 : "꺼짐: 아무것도 읽지 않아요. 누르면 켜져요.")
        .accessibilityElement()
        .accessibilityLabel("Pointer AI")
        .accessibilityValue(on ? "켜짐" : "꺼짐")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { settings.enabled.toggle() }
    }
}
#endif
