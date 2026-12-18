#if canImport(AppKit)
import AppKit
import SwiftUI

/// The on-screen on/off switch. It floats above every app and Space, never takes focus,
/// and can be dragged anywhere; its position is remembered.
final class TogglePanel {
    private let panel: NSPanel
    private static let originKey = "togglePanelOrigin"

    init(settings: Settings) {
        // Room around the capsule for its border and shadow, so neither is clipped at the window edge.
        let size = NSSize(width: 196 + 16, height: 48 + 16)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the capsule draws its own soft shadow (a window shadow looks jagged here)
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: ToggleView(settings: settings))
        panel.setFrameOrigin(Self.savedOrigin(size: size))
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            guard let o = self?.panel.frame.origin else { return }
            UserDefaults.standard.set(NSStringFromPoint(o), forKey: Self.originKey)
        }
    }

    private static func savedOrigin(size: NSSize) -> NSPoint {
        if let s = UserDefaults.standard.string(forKey: originKey) {
            let p = NSPointFromString(s)
            if NSScreen.screens.contains(where: { NSPointInRect(p, $0.frame) }) { return p }
        }
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: vf.maxX - size.width - 20, y: vf.minY + 20) // bottom-right
    }

    func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
}

// KRDS-style switch: blue track when on, gray when off, white handle with a state icon,
// a fixed noun label to the right, and the state as separate text. Colors keep at least
// 3:1 contrast against the white surface (WCAG 2.1 non-text contrast, as KRDS asks).
private let krdsPrimary = Color(red: 0x25 / 255, green: 0x6E / 255, blue: 0xF4 / 255) // #256EF4
private let krdsOffTrack = Color(red: 0x6D / 255, green: 0x78 / 255, blue: 0x82 / 255) // #6D7882
private let krdsText = Color(red: 0x1E / 255, green: 0x21 / 255, blue: 0x24 / 255) // #1E2124
private let krdsSubtle = Color(red: 0x58 / 255, green: 0x61 / 255, blue: 0x6A / 255) // #58616A

/// KRDS switch, large size (krds-uiux _switch.scss): 40x24 track, 24pt white handle with a
/// 2pt border in the track color, ✓ (on) / ✕ (off) icon, .4s cubic-bezier(.4,0,.23,1).
struct KRDSSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        let track = on ? krdsPrimary : krdsOffTrack
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(track).frame(width: 40, height: 24)
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(track, lineWidth: 2))
                .overlay(
                    Image(systemName: on ? "checkmark" : "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(track)
                )
                .frame(width: 24, height: 24)
        }
        .frame(width: 40, height: 24)
        .animation(.timingCurve(0.4, 0, 0.23, 1, duration: 0.4), value: on)
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}

struct ToggleView: View {
    @ObservedObject var settings: Settings

    var body: some View {
        let on = settings.enabled
        HStack(spacing: 8) {
            Toggle("Pointer AI", isOn: $settings.enabled)
                .toggleStyle(KRDSSwitchStyle())
                .labelsHidden()
                .accessibilityLabel("Pointer AI")
                .accessibilityValue(on ? "켜짐" : "꺼짐")
            // Label stays the same in both states; the state is shown as separate text.
            Text("Pointer AI")
                .font(.system(size: 17, weight: .semibold)) // KRDS medium label size
                .foregroundColor(krdsText)
                .onTapGesture { settings.enabled.toggle() }
            Text(on ? "켜짐" : "꺼짐")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(on ? krdsPrimary : krdsSubtle)
                .frame(width: 32, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(width: 196, height: 48)
        .background(
            Capsule().fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
        )
        // strokeBorder draws inside the shape, so the line is never cut off.
        .overlay(Capsule().strokeBorder(on ? krdsPrimary : Color(white: 0.8), lineWidth: on ? 2 : 1))
        .padding(8)
        .help(on ? "켜짐: 화면에서의 행동을 살펴보고 있어요" : "꺼짐: 아무것도 읽지 않아요")
    }
}
#endif
