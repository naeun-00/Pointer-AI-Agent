#if canImport(AppKit)
import AppKit
import PointerCore
import SwiftUI

/// A borderless panel that can still take keyboard focus, for the bubble's question field.
/// It stays non-activating: typing into it does not bring Pointer AI to the front.
private final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Floating panels that sit above every app and Space: a "thinking" dot and the response bubble.
/// They don't take focus, so the user's typing and clicking go on undisturbed, except when the user
/// clicks into the bubble's question field.
final class Overlay {
    private let bubblePanel: NSPanel
    private let dotPanel: NSPanel

    init() {
        bubblePanel = Overlay.makePanel(size: NSSize(width: 320, height: 120), keyable: true)
        bubblePanel.isMovableByWindowBackground = true // drag the bubble anywhere
        bubblePanel.hasShadow = false // the bubble draws its own soft shadow inside a transparent margin
        dotPanel = Overlay.makePanel(size: NSSize(width: 18, height: 18))
        dotPanel.ignoresMouseEvents = true
        dotPanel.hasShadow = false
        dotPanel.contentView = NSHostingView(rootView: ThinkingDot())
    }

    private static func makePanel(size: NSSize, keyable: Bool = false) -> NSPanel {
        let rect = NSRect(origin: .zero, size: size)
        let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        let p: NSPanel = keyable ? BubblePanel(contentRect: rect, styleMask: style, backing: .buffered, defer: true)
                        : NSPanel(contentRect: rect, styleMask: style, backing: .buffered, defer: true)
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
            dotPanel.setFrameOrigin(NSPoint(x: cursor.x + 12, y: cursor.y - 30)) // just below-right of the arrow tip
            dotPanel.orderFrontRegardless()
        } else {
            dotPanel.orderOut(nil)
        }
    }

    /// Shows a bubble. `ask` answers a question typed into it, given the earlier questions and answers.
    func show(_ r: Inference, at cursor: NSPoint,
              ask: @escaping (String, [AskRequest.Turn]) async throws -> String) {
        // A fresh hosting view per bubble: its fitting size is correct immediately,
        // unlike an existing view waiting for SwiftUI's next update pass.
        isEngaged = false
        let view = BubbleView(inference: r,
                              ask: ask,
                              onClose: { [weak self] in self?.hide() },
                              onEngage: { [weak self] in self?.isEngaged = true },
                              onResize: { [weak self] size in self?.resizeBubble(to: size) })
        let hosting = NSHostingView(rootView: view)
        var size = hosting.fittingSize
        if size.width < 10 || size.height < 10 { size = NSSize(width: 300, height: 120) }
        hosting.frame = NSRect(origin: .zero, size: size)
        bubblePanel.contentView = hosting
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Open the bubble exactly where the thinking dot was: its top-left at the dot.
        // The panel is larger than the card by the shadow margin on every side.
        let m = BubbleView.shadowMargin
        var x = cursor.x + 12 - m
        var y = cursor.y - 12 - size.height + m
        if x + size.width - m > vf.maxX - 8 { x = max(vf.minX + 8 - m, cursor.x - size.width - 12 + m) }
        if y + m < vf.minY + 8 { y = min(vf.maxY - size.height - 8 + m, cursor.y + 12 - m) }
        bubblePanel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        bubblePanel.alphaValue = 0
        bubblePanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; bubblePanel.animator().alphaValue = 1 }
        // Stays until the user presses ×.
    }

    /// Grows or shrinks the bubble as answers come in, keeping its top edge where it is.
    private func resizeBubble(to size: CGSize) {
        guard bubblePanel.isVisible, size.width > 10, size.height > 10 else { return }
        var f = bubblePanel.frame
        guard abs(f.height - size.height) > 0.5 || abs(f.width - size.width) > 0.5 else { return }
        let top = f.maxY
        f.size = size
        f.origin.y = top - size.height
        if let vf = bubblePanel.screen?.visibleFrame, f.minY + BubbleView.shadowMargin < vf.minY + 8 {
            f.origin.y = vf.minY + 8 - BubbleView.shadowMargin // keep the bottom (and the question field) on screen
        }
        bubblePanel.setFrame(f, display: true)
        bubblePanel.invalidateShadow()
    }

    func hide() {
        isEngaged = false
        bubblePanel.orderOut(nil)
    }

    var isShowing: Bool { bubblePanel.isVisible }
    /// True once the user starts using the open bubble (clicks the question field or asks something).
    /// An untouched bubble is simply replaced when a new behavior is detected.
    private(set) var isEngaged = false
    /// Whether a screen point (Cocoa coordinates) is over the open bubble.
    func bubbleContains(_ p: NSPoint) -> Bool { bubblePanel.isVisible && bubblePanel.frame.contains(p) }
}

private let kindLabel = ["compare": "비교", "rephrase": "표현", "explain": "설명", "related": "관련 정보"]
private let accent = Color(red: 0.43, green: 0.37, blue: 0.99)

private func hex(_ v: UInt32) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

/// KRDS text input, small size, light theme: 40pt tall, rounded corners, 15pt text, 16pt side padding,
/// a 1pt border that turns 2pt in the active color while focused, and an error color for failures.
/// Text colors on the white bubble (KRDS gray scale).
private let ink = hex(0x1E2124)
private let ink2 = hex(0x464C53)
private let ink3 = hex(0x6D7882)

private enum Field {
    static let height: CGFloat = 40
    static let radius: CGFloat = 12 // rounder than KRDS small (6) to match the bubble
    static let font: CGFloat = 15
    static let padding: CGFloat = 16
    static let surface = Color.white
    static let border = hex(0x58616A)      // KRDS border, ≥ 3:1 against white
    static let placeholder = hex(0x8A949E)
    static let text = hex(0x1E2124)
    static let error = hex(0xDE3412)       // KRDS danger
    static let maxLength = 500
}

/// Extra space between lines so text sits at 150% line height (the font's own leading is about 120%).
private func bodyLineGap(_ size: CGFloat) -> CGFloat {
    let natural = NSFont.systemFont(ofSize: size)
    let lineHeight = natural.ascender - natural.descender + natural.leading
    return max(0, size * 1.5 - lineHeight)
}

private struct SizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Lets the user drag the bubble by any spot that is not a control.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct BubbleView: View {
    /// Transparent space around the card so its shadow is not cut off by the panel's edge.
    static let shadowMargin: CGFloat = 28
    let inference: Inference
    let ask: (String, [AskRequest.Turn]) async throws -> String
    let onClose: () -> Void
    let onEngage: () -> Void
    let onResize: (CGSize) -> Void
    @State private var copied = false
    @State private var turns: [AskRequest.Turn] = []
    @State private var question = ""
    @State private var pending: String?
    @State private var errorText: String?
    @FocusState private var focused: Bool

    private var hint: String {
        copied ? "복사했어요" : (inference.suggestions.isEmpty ? "" : "누르면 복사돼요")
    }
    private var canSend: Bool {
        pending == nil && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let r = inference
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 6) {
                Text(kindLabel[r.kind] ?? "Pointer")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .foregroundColor(.white)
                    .background(Capsule().fill(accent))
                Text(r.title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                Button(action: onClose) { Text("×").font(.system(size: 14)) }
                    .buttonStyle(.plain).foregroundColor(ink2)
                    .accessibilityLabel("닫기")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            separator
            // Content: the nudge, its suggestions and any follow-up answers
            VStack(alignment: .leading, spacing: 8) {
            Text(r.body)
                .font(.system(size: 13))
                .lineSpacing(bodyLineGap(13))
                .foregroundColor(ink)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(r.suggestions, id: \.self) { s in
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s, forType: .string)
                    copied = true
                } label: {
                    Text(s).font(.system(size: 13)).lineSpacing(bodyLineGap(13)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
            if !hint.isEmpty {
                Text(hint).font(.system(size: 11)).foregroundColor(ink3)
            }
            conversation
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            separator
            // Question
            questionField
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        }
        .foregroundColor(ink)
        .frame(width: 320, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white)
                WindowDragArea()
            }
        )
        // A faint hairline so the dark edge still reads on dark windows, and a soft, wide shadow
        // (a tight contact shadow plus a large diffuse one) like a floating popover.
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.black.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 10)
        .padding(Self.shadowMargin)
        .background(GeometryReader { g in Color.clear.preference(key: SizeKey.self, value: g.size) })
        .onPreferenceChange(SizeKey.self, perform: onResize)
    }

    /// A full-width hairline between the bubble's sections.
    private var separator: some View {
        Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
    }

    /// Earlier questions and answers in this bubble.
    @ViewBuilder private var conversation: some View {
        if !turns.isEmpty || pending != nil {
            VStack(alignment: .leading, spacing: 8) {
                // The last three exchanges; older ones still go to the server as context.
                ForEach(Array(turns.suffix(3).enumerated()), id: \.offset) { _, t in
                    turn(question: t.question, answer: Text(t.answer))
                }
                if let q = pending {
                    turn(question: q, answer: Text("답변을 쓰고 있어요…").foregroundColor(ink3))
                }
            }
            .padding(.top, 4)
        }
    }

    private func turn(question: String, answer: Text) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(question)
                .font(.system(size: 12, weight: .semibold))
                .lineSpacing(bodyLineGap(12))
                .foregroundColor(ink2)
            answer
                .font(.system(size: 13))
                .lineSpacing(bodyLineGap(13))
                .foregroundColor(ink)
                .textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// KRDS text input: visible label, the field with a send button, and an error line below when sending fails.
    private var questionField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("더 궁금한 점이 있나요?")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(ink)
                .onTapGesture { focused = true } // clicking the label focuses the field
            HStack(spacing: 4) {
                TextField("", text: $question,
                          prompt: Text("예: 더 쉽게 설명해 줘").foregroundColor(Field.placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: Field.font))
                    .foregroundColor(Field.text)
                    .focused($focused)
                    .onChange(of: focused) { f in if f { onEngage() } }
                    .disabled(pending != nil)
                    .onSubmit(send)
                    .onChange(of: question) { q in
                        if q.count > Field.maxLength { question = String(q.prefix(Field.maxLength)) }
                        if errorText != nil { errorText = nil }
                    }
                    .accessibilityLabel("Pointer AI에게 더 물어보기")
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(canSend ? .white : ink3)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(canSend ? accent : Color.black.opacity(0.06)))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("보내기")
            }
            .padding(.leading, Field.padding).padding(.trailing, 2)
            .frame(height: Field.height)
            .background(RoundedRectangle(cornerRadius: Field.radius, style: .continuous).fill(Field.surface))
            .overlay(
                RoundedRectangle(cornerRadius: Field.radius, style: .continuous)
                    .strokeBorder(errorText != nil ? Field.error : (focused ? accent : Field.border),
                                  lineWidth: focused || errorText != nil ? 2 : 1)
            )
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            if let e = errorText {
                Text(e).font(.system(size: 12)).lineSpacing(bodyLineGap(12)).foregroundColor(Field.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pending == nil, !q.isEmpty else { return }
        onEngage()
        pending = q
        question = ""
        errorText = nil
        let history = turns
        Task { @MainActor in
            do {
                let a = try await ask(q, history)
                turns.append(.init(question: q, answer: a))
            } catch PointerClientError.http(422) {
                errorText = "이 질문에는 답하기 어려워요. 다르게 물어봐 주세요."
                question = q
            } catch PointerClientError.http(429) {
                errorText = "요청이 많아요. 잠시 후 다시 보내 주세요."
                question = q
            } catch {
                errorText = "답변을 가져오지 못했어요. 다시 보내 주세요."
                question = q
            }
            pending = nil
            focused = true
        }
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
