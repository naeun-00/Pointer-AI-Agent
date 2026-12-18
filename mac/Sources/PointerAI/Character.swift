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
    static let visor = path(SVGPath.parse(CharacterGeometry.visor))
    static let slits: Path = {
        var p = Path()
        for e in CharacterGeometry.pupils {
            p.addRoundedRect(in: CGRect(x: e.cx - e.w / 2, y: e.cy - e.h / 2, width: e.w, height: e.h),
                             cornerSize: CGSize(width: e.r, height: e.r), style: .continuous)
        }
        return p
    }()
}

struct DesignShape: Shape {
    let source: Path
    func path(in rect: CGRect) -> Path { source.applying(Geo.transform(in: rect)) }
}

private let ink = Color(red: 0.04, green: 0.04, blue: 0.045)
private let offBody = Color(red: 0x7E / 255, green: 0x7E / 255, blue: 0x86 / 255) // #7E7E86
private let offVisor = Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE8 / 255) // #E4E4E8

// MARK: - faces

/// Black body with soft top-left light and a drop shadow.
private struct CharacterBody: View {
    var body: some View {
        DesignShape(source: Geo.body)
            .fill(RadialGradient(colors: [Color(red: 0.15, green: 0.15, blue: 0.17), ink, .black],
                                 center: UnitPoint(x: 0.35, y: 0.25), startRadius: 0, endRadius: 60))
            .shadow(color: .black.opacity(0.28), radius: 5, y: 4)
    }
}

/// The default "on" face: a white goggle band with two rounded pupils.
/// While the user is active, the pupils turn into bouncing meter bars.
private struct IdleFace: View {
    var exploring = false
    var body: some View {
        ZStack {
            CharacterBody()
            DesignShape(source: Geo.visor).fill(Color.white)
            if exploring {
                TimelineView(.animation) { ctx in
                    MeterEyes(t: ctx.date.timeIntervalSinceReferenceDate).fill(ink)
                }
                .transition(.opacity)
            } else {
                DesignShape(source: Geo.slits).fill(ink)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: exploring)
    }
}

private struct MeterEyes: Shape {
    let t: Double
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = CharacterGeometry.meterBarWidth
        for eye in CharacterGeometry.pupils {
            for bar in CharacterGeometry.meterBars(t: t) {
                let r = CGRect(x: eye.cx + bar.dx - w / 2, y: eye.cy - bar.h / 2, width: w, height: bar.h)
                p.addRoundedRect(in: r, cornerSize: CGSize(width: w / 2, height: w / 2))
            }
        }
        return p.applying(Geo.transform(in: rect))
    }
}

/// Off: the same character, flat and gray, with no light or shadow.
private struct OffFace: View {
    var body: some View {
        ZStack {
            DesignShape(source: Geo.body).fill(offBody)
            DesignShape(source: Geo.visor).fill(offVisor)
            DesignShape(source: Geo.slits).fill(offBody)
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
                OffFace().frame(height: bodyHeight)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else if model.mood == .error {
                ErrorFace().frame(height: bodyHeight)
                    .transition(.opacity)
            } else if model.mood == .loading || Date().timeIntervalSince(model.loadingChangedAt) < CharacterModel.morph + 0.1 {
                LoadingLayer(changedAt: model.loadingChangedAt, loading: model.mood == .loading, bodyHeight: bodyHeight)
            } else {
                IdleFace(exploring: model.exploring).frame(height: bodyHeight)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: bodyHeight * 1.5, height: bodyHeight * 1.5)
        .contentShape(Rectangle())
        .onTapGesture { settings.enabled.toggle() }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: on)
        .animation(.easeInOut(duration: 0.25), value: model.mood)
        .help(on ? "켜짐: 화면에서의 행동을 살펴보고 있어요. 누르면 꺼져요." : "꺼짐: 아무것도 읽지 않아요. 누르면 켜져요.")
        .accessibilityElement()
        .accessibilityLabel("Pointer AI")
        .accessibilityValue(on ? "켜짐" : "꺼짐")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { settings.enabled.toggle() }
    }
}
#endif
