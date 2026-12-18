#if canImport(AppKit)
import AppKit
import PointerCore
import SwiftUI

/// The on-screen character that is also the on/off switch. It floats above every app and Space,
/// never takes focus, and can be dragged anywhere; its position is remembered.
final class TogglePanel {
    private let panel: NSPanel
    private let character: CharacterModel
    private var monitors: [Any] = []
    private let petting: PetDetector
    private static let originKey = "togglePanelOrigin"

    static let bodyHeight: CGFloat = 78

    init(settings: Settings, character: CharacterModel) {
        // Room around the body for its shadow and the spread of the loading dots.
        let side = Self.bodyHeight * 1.5
        let size = NSSize(width: side, height: side)
        self.character = character
        // Stroking counts within the body and a ring of about 0.4 body heights around it.
        petting = PetDetector(reach: Double(Self.bodyHeight) * 0.9, minRadius: Double(Self.bodyHeight) * 0.12)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the character draws its own soft shadow
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: CharacterView(settings: settings, model: character, bodyHeight: Self.bodyHeight))
        panel.setFrameOrigin(Self.savedOrigin(size: size))
        panel.acceptsMouseMovedEvents = true
        watchForPetting()
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            guard let o = self?.panel.frame.origin else { return }
            UserDefaults.standard.set(NSStringFromPoint(o), forKey: Self.originKey)
        }
    }

    private static func savedOrigin(size: NSSize) -> NSPoint {
        if let s = UserDefaults.standard.string(forKey: originKey) {
            var p = NSPointFromString(s)
            if let screen = NSScreen.screens.first(where: { NSPointInRect(p, $0.frame) }) {
                // Keep the whole panel on screen, even if it grew since the position was saved.
                let vf = screen.visibleFrame
                p.x = min(max(p.x, vf.minX), vf.maxX - size.width)
                p.y = min(max(p.y, vf.minY), vf.maxY - size.height)
                return p
            }
        }
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: vf.maxX - size.width - 20, y: vf.minY + 20) // bottom-right
    }

    /// Petting works over our own panel (local events) and just outside it, over other apps (global events).
    /// Only cursor positions are used, never what is under them.
    private func watchForPetting() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.cursorMoved()
            return e
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.cursorMoved()
        }) { monitors.append(global) }
    }

    private func cursorMoved() {
        guard panel.isVisible else { return }
        let p = NSEvent.mouseLocation
        let f = panel.frame
        // Screen y grows upward; the detector only cares about angles and distances.
        if petting.move(dx: Double(p.x - f.midX), dy: Double(p.y - f.midY), t: ProcessInfo.processInfo.systemUptime) {
            character.pet()
        }
    }

    func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
}
#endif
