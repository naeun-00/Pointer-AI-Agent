#if canImport(AppKit)
import AppKit
import SwiftUI

/// The on-screen on/off switch. It floats above every app and Space, never takes focus,
/// and can be dragged anywhere; its position is remembered.
final class TogglePanel {
    private let panel: NSPanel
    private static let originKey = "togglePanelOrigin"

    init(settings: Settings) {
        let size = NSSize(width: 178, height: 44)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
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

struct KRDSSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule()
                .fill(on ? krdsPrimary : krdsOffTrack)
                .frame(width: 44, height: 24)
            Circle()
                .fill(Color.white)
                .frame(width: 20, height: 20)
                .overlay(
                    Image(systemName: on ? "checkmark" : "minus")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(on ? krdsPrimary : krdsOffTrack)
                )
                .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                .padding(2)
        }
        .animation(.easeOut(duration: 0.15), value: on)
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}

struct ToggleView: View {
    @ObservedObject var settings: Settings

    var body: some View {
        let on = settings.enabled
        HStack(spacing: 10) {
            Toggle("Pointer AI", isOn: $settings.enabled)
                .toggleStyle(KRDSSwitchStyle())
                .labelsHidden()
                .accessibilityLabel("Pointer AI")
                .accessibilityValue(on ? "켜짐" : "꺼짐")
            // Label stays the same in both states; the state is shown as separate text.
            Text("Pointer AI")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(krdsText)
                .onTapGesture { settings.enabled.toggle() }
            Text(on ? "켜짐" : "꺼짐")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(on ? krdsPrimary : krdsSubtle)
                .frame(width: 28, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(width: 178, height: 44)
        .background(Capsule().fill(Color.white))
        .overlay(Capsule().stroke(on ? krdsPrimary : Color(white: 0.8), lineWidth: on ? 2 : 1))
        .help(on ? "켜짐: 화면에서의 행동을 살펴보고 있어요" : "꺼짐: 아무것도 읽지 않아요")
    }
}
#endif
