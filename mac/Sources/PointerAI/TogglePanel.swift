#if canImport(AppKit)
import AppKit
import SwiftUI

/// The on-screen on/off switch. It floats above every app and Space, never takes focus,
/// and can be dragged anywhere; its position is remembered.
final class TogglePanel {
    private let panel: NSPanel
    private static let originKey = "togglePanelOrigin"

    init(settings: Settings) {
        let size = NSSize(width: 168, height: 40)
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

private let accent = Color(red: 0.43, green: 0.37, blue: 0.99)

struct ToggleView: View {
    @ObservedObject var settings: Settings

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: settings.enabled ? "cursorarrow.rays" : "cursorarrow")
                .font(.system(size: 13, weight: .semibold))
            Text("Pointer AI").font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 4)
            Toggle("", isOn: $settings.enabled)
                .toggleStyle(.switch)
                .tint(accent)
                .labelsHidden()
                .controlSize(.small)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .frame(width: 168, height: 40)
        .background(Capsule().fill(Color(red: 0.11, green: 0.11, blue: 0.14).opacity(settings.enabled ? 0.96 : 0.8)))
        .overlay(Capsule().stroke(settings.enabled ? accent : Color.white.opacity(0.15), lineWidth: 1))
        .help(settings.enabled ? "켜짐: 화면에서의 행동을 살펴보고 있어요" : "꺼짐: 아무것도 읽지 않아요")
    }
}
#endif
