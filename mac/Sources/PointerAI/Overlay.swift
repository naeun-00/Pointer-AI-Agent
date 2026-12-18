#if canImport(AppKit)
import AppKit
import PointerCore
import SwiftUI

/// A borderless panel that can still take keyboard focus, for the bubble's question field.
/// It stays non-activating: typing into it does not bring Pointer AI to the front.
private final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The app has no Edit menu (it lives in the menu bar), so route the usual editing shortcuts here:
    /// ⌘C copies selected bubble text, ⌘A selects all, and ⌘V / ⌘X / ⌘Z work in the question field.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods == .command || mods == [.command, .shift], let key = event.charactersIgnoringModifiers?.lowercased()
        else { return super.performKeyEquivalent(with: event) }
        let action: Selector?
        switch (key, mods.contains(.shift)) {
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("a", false): action = #selector(NSText.selectAll(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true): action = Selector(("redo:"))
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Floating panels that sit above every app and Space: a "thinking" dot and the response bubble.
/// They don't take focus, so the user's typing and clicking go on undisturbed, except when the user
/// clicks into the bubble's question field.
final class Overlay {
    private let bubblePanel: NSPanel
    private let dotPanel: NSPanel

    init() {
        bubblePanel = Overlay.makePanel(size: NSSize(width: 320, height: 120), keyable: true)
        // Drag the bubble by its header; elsewhere a drag selects text.
        bubblePanel.isMovableByWindowBackground = false
        bubblePanel.hasShadow = false // the bubble draws its own soft shadow inside a transparent margin
        // Any click (also on text, to select it) makes the bubble key so ⌘C works; it is still
        // non-activating, so the app the user was in stays in front.
        bubblePanel.becomesKeyOnlyIfNeeded = false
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
    /// Opens the history window; set by the app.
    var onOpenHistory: (() -> Void)?
    /// The user closed the bubble with ×; set by the tracker to stay quiet for a while.
    var onDismiss: (() -> Void)?

    func show(_ r: Inference, at cursor: NSPoint,
              ask: @escaping (String, [AskRequest.Turn]) async throws -> String,
              onAnswer: @escaping (AskRequest.Turn) -> Void = { _ in }) {
        // A fresh hosting view per bubble: its fitting size is correct immediately,
        // unlike an existing view waiting for SwiftUI's next update pass.
        isEngaged = false
        let view = BubbleView(inference: r,
                              ask: ask,
                              onClose: { [weak self] in self?.onDismiss?(); self?.hide() },
                              onHistory: { [weak self] in self?.onOpenHistory?() },
                              onAnswer: onAnswer,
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

/// Text colors on the white bubble (KRDS gray scale).
private let ink = hex(0x1E2124)
private let ink2 = hex(0x464C53)
private let ink3 = hex(0x6D7882)

/// Type sizes (KRDS scale; nothing in the bubble is smaller than 12pt).
private enum Type {
    static let title: CGFloat = 14  // bold
    static let body: CGFloat = 13
    static let small: CGFloat = 12  // the minimum
}

/// Spacing on KRDS's 4pt scale.
private enum Space {
    static let side: CGFloat = 16   // left and right inside the bubble
    static let item: CGFloat = 8    // between items in a section
}

/// The question composer. It keeps KRDS's text-input rules (a visible label, placeholder only as an
/// example, a visible focus state, an error message under the field) in a softer card style:
/// rounded corners, a faint edge and a light shadow instead of a dark outline.
private enum Field {
    static let radius: CGFloat = 12
    static let font: CGFloat = 13
    static let surface = Color.white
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
    let onHistory: () -> Void
    let onAnswer: (AskRequest.Turn) -> Void
    let onEngage: () -> Void
    let onResize: (CGSize) -> Void
    @State private var copied = false
    /// The card's size, changed by dragging its right edge, bottom edge or corner.
    /// The width is remembered for the next bubble; a nil height fits the content.
    @AppStorage("bubbleWidth") private var cardWidth: Double = 280
    @State private var cardHeight: CGFloat?
    @State private var dragStart: CGSize?
    @State private var measuredHeight: CGFloat = 0
    @State private var copiedAll = false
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
            HStack(alignment: .center, spacing: 8) {
                Text(kindLabel[r.kind] ?? "Pointer")
                    .font(.system(size: Type.small, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(Capsule().fill(accent))
                    .fixedSize()
                Text(r.title)
                    .font(.system(size: Type.title, weight: .bold))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    headerButton("clock.arrow.circlepath", label: "지난 답변 보기", action: onHistory)
                    headerButton("xmark", label: "닫기", action: onClose)
                }
            }
            .frame(minHeight: 32)
            .padding(.leading, Space.side).padding(.trailing, 8).padding(.vertical, 8)
            .background(WindowDragArea()) // grab the header to move the bubble
            separator
            contentSection
            // Question
            questionField
                .padding(.horizontal, Space.side).padding(.bottom, 16)
        }
        .foregroundColor(ink)
        .frame(width: CGFloat(cardWidth), height: cardHeight, alignment: .topLeading)
        .background(GeometryReader { g in Color.clear.onAppear { measuredHeight = g.size.height }
            .onChange(of: g.size.height) { measuredHeight = $0 } })
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white)
        )
        // A faint hairline so the dark edge still reads on dark windows, and a soft, wide shadow
        // (a tight contact shadow plus a large diffuse one) like a floating popover.
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.black.opacity(0.06), lineWidth: 1))
        .overlay(resizeHandles)
        .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 10)
        .padding(Self.shadowMargin)
        .background(GeometryReader { g in Color.clear.preference(key: SizeKey.self, value: g.size) })
        .onPreferenceChange(SizeKey.self, perform: onResize)
    }

    // MARK: Resizing

    static let minWidth: CGFloat = 240, maxWidth: CGFloat = 640
    static let minHeight: CGFloat = 180
    static var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 900) * 0.8 - 2 * shadowMargin }

    /// The text part of the bubble. Once the user sets a height, it scrolls inside it.
    @ViewBuilder private var contentSection: some View {
        if cardHeight != nil {
            ScrollView(.vertical, showsIndicators: true) { content }
                .frame(maxHeight: .infinity)
        } else {
            content
        }
    }

    /// Thin grab strips on the right and bottom edges and a grip in the bottom-right corner.
    /// The top-left corner stays put. Double-click the grip to go back to the size that fits.
    private var resizeHandles: some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Color.clear.frame(width: 6).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    .gesture(resizeDrag(width: true, height: false))
            }
            .padding(.vertical, 16)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Color.clear.frame(height: 6).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
                    .gesture(resizeDrag(width: false, height: true))
            }
            .padding(.horizontal, 16)
            ResizeGrip()
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { cardWidth = 280; cardHeight = nil }
                .gesture(resizeDrag(width: true, height: true))
                .help("드래그해서 크기 조절 · 두 번 눌러 원래 크기로")
                .accessibilityLabel("말풍선 크기 조절")
        }
    }

    private func resizeDrag(width: Bool, height: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                let start = dragStart ?? CGSize(width: CGFloat(cardWidth), height: cardHeight ?? measuredHeight)
                if dragStart == nil { dragStart = start }
                if width {
                    cardWidth = Double(min(Self.maxWidth, max(Self.minWidth, start.width + v.translation.width)))
                }
                if height {
                    cardHeight = min(Self.maxHeight, max(Self.minHeight, start.height + v.translation.height))
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    /// The nudge, its suggestions and any follow-up answers.
    @ViewBuilder private var content: some View {
            let r = inference
            VStack(alignment: .leading, spacing: Space.item) {
            SelectableText(r.body, size: Type.body, color: NSColor(ink))
                .frame(maxWidth: .infinity, alignment: .leading) // drag to select, then ⌘C or right-click 복사
            // Actions under the text, like a chat reply: copy everything in the bubble.
            Button(action: copyAll) {
                Image(systemName: copiedAll ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(ink3)
            .help(copiedAll ? "복사했어요" : "전체 복사")
            .accessibilityLabel(copiedAll ? "복사했어요" : "전체 복사")
            .padding(.leading, -7).padding(.top, 1).padding(.bottom, -4) // 1.5× the gap above it
            ForEach(r.suggestions, id: \.self) { s in
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s, forType: .string)
                    copied = true
                } label: {
                    Text(s).font(.system(size: Type.body)).lineSpacing(bodyLineGap(Type.body)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
            if !hint.isEmpty {
                Text(hint).font(.system(size: Type.small)).foregroundColor(ink3)
            }
            conversation
            }
            .padding(.horizontal, Space.side).padding(.top, 14).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// An icon button in the header: same size and baseline as its neighbours, 32pt hit area.
    private func headerButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(ink2)
        .help(label)
        .accessibilityLabel(label)
    }

    /// A full-width hairline between the bubble's sections.
    private var separator: some View {
        Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
    }

    /// Earlier questions and answers in this bubble.
    @ViewBuilder private var conversation: some View {
        if !turns.isEmpty || pending != nil {
            VStack(alignment: .leading, spacing: 16) {
                // The last three exchanges; older ones still go to the server as context.
                ForEach(Array(turns.suffix(3).enumerated()), id: \.offset) { _, t in
                    turn(question: t.question, answer: t.answer)
                }
                if let q = pending {
                    turn(question: q, answer: nil)
                }
            }
            .padding(.top, 8)
        }
    }

    /// One exchange, laid out like a chat so it is clear who is speaking:
    /// the user's question on the right in a tinted bubble, Pointer AI's answer on the left
    /// under its own name, with a divider line in between exchanges.
    private func turn(question: String, answer: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // The user
            VStack(alignment: .trailing, spacing: 4) {
                Text("나")
                    .font(.system(size: Type.small, weight: .semibold))
                    .foregroundColor(ink3)
                SelectableText(question, size: Type.body, color: NSColor(ink))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(UnevenBubble(tail: .trailing).fill(accent.opacity(0.10)))
            }
            .padding(.leading, 32)
            .frame(maxWidth: .infinity, alignment: .trailing)
            // Pointer AI
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(accent).frame(width: 8, height: 8)
                    Text("Pointer AI")
                        .font(.system(size: Type.small, weight: .semibold))
                        .foregroundColor(accent)
                }
                if let answer {
                    SelectableText(answer, size: Type.body, color: NSColor(ink))
                } else {
                    Text("답변을 쓰고 있어요…").font(.system(size: Type.body)).foregroundColor(ink3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 12)
        .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.06)).frame(height: 1) }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// KRDS text input: visible label, the field with a send button, and an error line below when sending fails.
    private var questionField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("더 궁금한 점이 있나요?")
                .font(.system(size: Type.body, weight: .semibold))
                .foregroundColor(ink2)
                .onTapGesture { focused = true } // clicking the label focuses the field
            // A soft card: the question on top, the send button tucked in the bottom-right corner.
            VStack(alignment: .leading, spacing: 6) {
                TextField("", text: $question,
                          prompt: Text("예: 더 쉽게 설명해 줘").foregroundColor(Field.placeholder),
                          axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .font(.system(size: Field.font))
                    .lineSpacing(bodyLineGap(Field.font))
                    .foregroundColor(Field.text)
                    .focused($focused)
                    .onChange(of: focused) { f in if f { onEngage() } }
                    .disabled(pending != nil)
                    .onSubmit(send)
                    .onChange(of: question) { q in
                        // Return sends; the vertical field would otherwise keep the newline.
                        if q.hasSuffix("\n") { question = String(q.dropLast()); send(); return }
                        if q.count > Field.maxLength { question = String(q.prefix(Field.maxLength)) }
                        if errorText != nil { errorText = nil }
                    }
                    .accessibilityLabel("Pointer AI에게 더 물어보기")
                HStack {
                    Spacer()
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(canSend ? .white : ink3)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(canSend ? ink : Color.black.opacity(0.06)))
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel("보내기")
                    .animation(.easeOut(duration: 0.15), value: canSend)
                }
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.top, 10).padding(.bottom, 6)
            .background(RoundedRectangle(cornerRadius: Field.radius, style: .continuous).fill(Field.surface))
            .overlay(
                RoundedRectangle(cornerRadius: Field.radius, style: .continuous)
                    .strokeBorder(errorText != nil ? Field.error
                                  : (focused ? accent.opacity(0.45) : Color.black.opacity(0.06)),
                                  lineWidth: errorText != nil ? 1 : (focused ? 1 : 0.5))
            )
            .shadow(color: hex(0x5B7BB0).opacity(0.12), radius: 10, y: 4)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .animation(.easeOut(duration: 0.15), value: focused)
            if let e = errorText {
                Text(e).font(.system(size: Type.small)).lineSpacing(bodyLineGap(Type.small)).foregroundColor(Field.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Copies everything in the bubble: the text, any suggestions, and the questions and answers.
    private func copyAll() {
        var parts = [inference.title, inference.body]
        parts += inference.suggestions
        for t in turns { parts += ["Q. \(t.question)", t.answer] }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.filter { !$0.isEmpty }.joined(separator: "\n\n"), forType: .string)
        copiedAll = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedAll = false }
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
                let turn = AskRequest.Turn(question: q, answer: a)
                turns.append(turn)
                onAnswer(turn)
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

/// Read-only text that can be selected by dragging (part or all of it) and copied with ⌘C or the
/// right-click menu. SwiftUI's `.textSelection` was unreliable in this non-activating panel, so this
/// uses an AppKit text view, which also takes the first click and becomes first responder for ⌘C.
private struct SelectableText: NSViewRepresentable {
    let text: String
    let size: CGFloat
    let color: NSColor
    init(_ text: String, size: CGFloat, color: NSColor) { self.text = text; self.size = size; self.color = color }

    final class TextView: NSTextView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            window?.makeFirstResponder(self)
            super.mouseDown(with: event)
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            let m = NSMenu()
            let copy = NSMenuItem(title: "복사", action: #selector(copy(_:)), keyEquivalent: "c")
            copy.isEnabled = selectedRange().length > 0
            m.addItem(copy)
            m.addItem(NSMenuItem(title: "모두 선택", action: #selector(selectAll(_:)), keyEquivalent: "a"))
            return m
        }
        // Losing focus clears the highlight, like other apps.
        override func resignFirstResponder() -> Bool {
            setSelectedRange(NSRange(location: selectedRange().location, length: 0))
            return super.resignFirstResponder()
        }
    }

    private var attributed: NSAttributedString {
        let font = NSFont.systemFont(ofSize: size)
        let style = NSMutableParagraphStyle()
        let line = (size * 1.5).rounded() // 150% line height
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        return NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: style,
        ])
    }

    func makeNSView(context: Context) -> TextView {
        let v = TextView(frame: .zero)
        v.isEditable = false
        v.isSelectable = true
        v.drawsBackground = false
        v.isRichText = false
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isVerticallyResizable = false
        v.isHorizontallyResizable = false
        v.selectedTextAttributes = [.backgroundColor: NSColor(red: 0.43, green: 0.37, blue: 0.99, alpha: 0.22)]
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.textStorage?.setAttributedString(attributed)
        return v
    }

    func updateNSView(_ v: TextView, context: Context) {
        if v.string != text { v.textStorage?.setAttributedString(attributed) }
    }

    @available(macOS 13.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, nsView v: TextView, context: Context) -> CGSize? {
        guard let lm = v.layoutManager, let tc = v.textContainer else { return nil }
        let width = proposal.width ?? 10_000
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let w = min(width, ceil(used.width)) // short text hugs its words (the question bubble)
        return CGSize(width: max(1, w), height: ceil(used.height))
    }
}

/// A rounded bubble with one smaller corner on the speaker's side, like a chat message.
private struct UnevenBubble: Shape {
    enum Side { case leading, trailing }
    let tail: Side
    func path(in r: CGRect) -> Path {
        let big: CGFloat = 12, small: CGFloat = 4
        let tl = big, tr = tail == .trailing ? small : big, bl = big, br = big
        var p = Path()
        p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + tr), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        p.addQuadCurve(to: CGPoint(x: r.maxX - br, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - bl), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
        p.addQuadCurve(to: CGPoint(x: r.minX + tl, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Two short diagonal lines in the bottom-right corner, like a window's resize grip.
private struct ResizeGrip: View {
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            for d in [5.0, 9.0] {
                p.move(to: CGPoint(x: size.width - 4, y: size.height - 4 - d))
                p.addLine(to: CGPoint(x: size.width - 4 - d, y: size.height - 4))
            }
            ctx.stroke(p, with: .color(Color.black.opacity(0.28)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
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
