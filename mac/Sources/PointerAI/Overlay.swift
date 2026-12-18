#if canImport(AppKit)
import AppKit
import PointerCore
import SwiftUI

/// Floating panels that sit above every app and Space: a "thinking" dot and the response bubble.
/// They never take focus, so the user's typing and clicking go on undisturbed.
final class Overlay {
    private let bubblePanel: NSPanel
    private let dotPanel: NSPanel
    private var hideTimer: Timer?

    init() {
        bubblePanel = Overlay.makePanel(size: NSSize(width: 320, height: 120))
        dotPanel = Overlay.makePanel(size: NSSize(width: 18, height: 18))
        dotPanel.ignoresMouseEvents = true
        dotPanel.hasShadow = false
        dotPanel.contentView = NSHostingView(rootView: ThinkingDot())
    }

    private static func makePanel(size: NSSize) -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }

    func thinking(_ on: Bool, at cursor: NSPoint) {
        if on {
            dotPanel.setFrameOrigin(NSPoint(x: cursor.x + 12, y: cursor.y - 30))
            dotPanel.orderFrontRegardless()
        } else {
            dotPanel.orderOut(nil)
        }
    }

    func show(_ r: Inference, at cursor: NSPoint) {
        // A fresh hosting view per bubble: its fitting size is correct immediately,
        // unlike an existing view waiting for SwiftUI's next update pass.
        let view = BubbleView(inference: r,
                              onClose: { [weak self] in self?.hide() },
                              onHover: { [weak self] inside in inside ? self?.hideTimer?.invalidate() : self?.armHide() })
        let hosting = NSHostingView(rootView: view)
        var size = hosting.fittingSize
        if size.width < 10 || size.height < 10 { size = NSSize(width: 300, height: 120) }
        hosting.frame = NSRect(origin: .zero, size: size)
        bubblePanel.contentView = hosting
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = cursor.x + 18
        var y = cursor.y - 18 - size.height
        if x + size.width > vf.maxX - 8 { x = max(vf.minX + 8, cursor.x - size.width - 18) }
        if y < vf.minY + 8 { y = min(vf.maxY - size.height - 8, cursor.y + 18) }
        bubblePanel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        bubblePanel.alphaValue = 0
        bubblePanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; bubblePanel.animator().alphaValue = 1 }
        armHide()
    }

    func hide() {
        hideTimer?.invalidate()
        bubblePanel.orderOut(nil)
    }

    var isShowing: Bool { bubblePanel.isVisible }

    private func armHide() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 14, repeats: false) { [weak self] _ in self?.hide() }
    }
}

private let kindLabel = ["compare": "비교", "rephrase": "표현", "explain": "설명", "related": "관련 정보"]
private let accent = Color(red: 0.43, green: 0.37, blue: 0.99)

struct BubbleView: View {
    let inference: Inference
    let onClose: () -> Void
    let onHover: (Bool) -> Void
    @State private var copied = false

    private var hint: String {
        copied ? "복사했어요" : (inference.suggestions.isEmpty ? "" : "누르면 복사돼요")
    }

    var body: some View {
        let r = inference
        VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(kindLabel[r.kind] ?? "Pointer")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(accent))
                    Text(r.title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Button(action: onClose) { Text("×").font(.system(size: 14)) }
                        .buttonStyle(.plain).opacity(0.6)
                }
                Text(r.body)
                    .font(.system(size: 13))
                    .foregroundColor(Color.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(r.suggestions, id: \.self) { s in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(s, forType: .string)
                        copied = true
                    } label: {
                        Text(s).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                if !hint.isEmpty {
                    Text(hint).font(.system(size: 11)).opacity(0.55)
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(minWidth: 180, maxWidth: 300, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.11, green: 0.11, blue: 0.14)))
            .onHover(perform: onHover)
    }
}

struct ThinkingDot: View {
    @State private var pulse = false
    var body: some View {
        Circle().fill(accent).frame(width: 10, height: 10)
            .overlay(Circle().stroke(accent.opacity(0.5), lineWidth: 2).scaleEffect(pulse ? 1.8 : 1).opacity(pulse ? 0 : 1))
            .frame(width: 18, height: 18)
            .onAppear { withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { pulse = true } }
    }
}
#endif
