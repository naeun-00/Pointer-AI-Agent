#if canImport(AppKit)
import AppKit
import ApplicationServices
import OSLog
import PointerCore

let axTrace = Logger(subsystem: "ai.pointer.mac", category: "ax")

/// Thin helpers over the macOS Accessibility API.
/// Reading other apps' text requires the user to allow Pointer AI under
/// System Settings > Privacy & Security > Accessibility.
enum AX {
    static let systemWide = AXUIElementCreateSystemWide()

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to the Accessibility settings.
    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v
    }

    static func string(_ el: AXUIElement, _ attr: String) -> String? {
        value(el, attr) as? String
    }

    static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = value(el, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        guard let arr = value(el, kAXChildrenAttribute) as? [AnyObject] else { return [] }
        return arr.compactMap { obj in
            CFGetTypeID(obj) == AXUIElementGetTypeID() ? (obj as! AXUIElement) : nil
        }
    }

    static func pid(_ el: AXUIElement) -> pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(el, &p)
        return p
    }

    static func role(_ el: AXUIElement) -> String? { string(el, kAXRoleAttribute) }
    static func subrole(_ el: AXUIElement) -> String? { string(el, kAXSubroleAttribute) }

    static func id(_ el: AXUIElement) -> String { "\(pid(el))-\(CFHash(el))" }

    /// Element under a point given in AX coordinates (top-left origin of the primary screen).
    static func element(at p: CGPoint) -> AXUIElement? {
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &el) == .success else { return nil }
        return el
    }

    static func focusedElement() -> AXUIElement? { element(systemWide, kAXFocusedUIElementAttribute) }

    /// Converts an AppKit screen point (bottom-left origin) to AX coordinates.
    static func axPoint(fromCocoa p: NSPoint) -> CGPoint {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: h - p.y)
    }

    private static let editableRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    static func isEditable(_ el: AXUIElement) -> Bool {
        if let r = role(el), editableRoles.contains(r) { return true }
        if let editable = value(el, "AXEditable") as? Bool { return editable }
        return false
    }

    static func isSensitive(_ el: AXUIElement) -> Bool {
        if Privacy.isSensitiveRole(role: role(el), subrole: subrole(el)) { return true }
        return Privacy.looksSensitive(label: label(of: el))
    }

    static func label(of el: AXUIElement) -> String? {
        for attr in ["AXPlaceholderValue", kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
            if let s = string(el, attr), !s.isEmpty { return s }
        }
        return nil
    }

    private static let containerRoles: Set<String> = ["AXGroup", "AXCell", "AXRow", "AXListItem", "AXHeading", "AXLink"]

    /// The readable block under the cursor: a paragraph-like container's text, or the element's own text.
    static func block(at p: CGPoint) -> Block? {
        guard let el = element(at: p), !isEditable(el), !isSensitive(el) else { return nil }
        var target = el
        var text = ownText(el)
        // Web pages and many apps split a paragraph into several static text runs: read the parent.
        if role(el) == "AXStaticText", let parent = element(el, kAXParentAttribute),
           let pr = role(parent), containerRoles.contains(pr)
        {
            let joined = children(parent).prefix(30).compactMap { ownText($0) }.joined(separator: " ")
            if joined.count > (text?.count ?? 0) {
                target = parent
                text = joined
            }
        }
        guard let raw = text else { return nil }
        let cleaned = Privacy.clean(raw)
        guard cleaned.count >= 15 else { return nil }
        return Block(id: id(target), text: cleaned)
    }

    private static func ownText(_ el: AXUIElement) -> String? {
        if let v = string(el, kAXValueAttribute), !v.isEmpty { return v }
        if let t = string(el, kAXTitleAttribute), !t.isEmpty { return t }
        if let d = string(el, kAXDescriptionAttribute), !d.isEmpty { return d }
        return nil
    }

    /// Text currently selected in the focused element, if the app exposes it.
    static func selectedText(pid: pid_t? = nil) -> (text: String, element: AXUIElement)? {
        func nonEmpty(_ s: String?) -> String? {
            guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return s
        }
        func fromFocused(_ el: AXUIElement, _ via: String) -> (String, AXUIElement)? {
            if isSensitive(el) { return nil }
            if let s = nonEmpty(string(el, kAXSelectedTextAttribute)) { return (s, el) }
            if let s = nonEmpty(markerSelection(el)) { return (s, el) }
            axTrace.info("selection: \(via, privacy: .public) focused role=\(role(el) ?? "-", privacy: .public) has none")
            return nil
        }
        // 1. The focused element, asked of the app itself (more reliable than the system-wide one
        //    in Electron and web apps), then of the system.
        if let pid {
            let app = AXUIElementCreateApplication(pid)
            if let el = element(app, kAXFocusedUIElementAttribute), let r = fromFocused(el, "app") { return r }
        }
        if let el = focusedElement(), let r = fromFocused(el, "system") { return r }
        // 2. Web pages (Chrome, Safari, Electron): the selection lives on the web area, reached from
        //    the element under the cursor, often only through text markers.
        if let start = element(at: axPoint(fromCocoa: NSEvent.mouseLocation)) {
            var el: AXUIElement? = start
            var roles: [String] = []
            for _ in 0..<15 {
                guard let cur = el else { break }
                if isSensitive(cur) { return nil }
                let r = role(cur) ?? "-"
                roles.append(r)
                if let s = nonEmpty(string(cur, kAXSelectedTextAttribute)) { return (s, cur) }
                if r == "AXWebArea" {
                    if let s = nonEmpty(markerSelection(cur)) { return (s, cur) }
                    break
                }
                el = element(cur, kAXParentAttribute)
            }
            axTrace.info("selection: under cursor \(roles.joined(separator: ">"), privacy: .public) has none")
        } else {
            axTrace.info("selection: nothing under cursor")
        }
        return nil
    }

    /// Selected text through text markers (WebKit and Chromium web areas).
    private static func markerSelection(_ el: AXUIElement) -> String? {
        guard let range = value(el, "AXSelectedTextMarkerRange") else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, "AXStringForTextMarkerRange" as CFString, range, &out) == .success
        else { return nil }
        return out as? String
    }

    /// The paragraph around the caret in an editable element (whole documents are never sent).
    static func editedParagraph(_ el: AXUIElement) -> String? {
        guard isEditable(el), !isSensitive(el), let value = string(el, kAXValueAttribute) else { return nil }
        var caret = value.utf16.count
        if let rv = AX.value(el, kAXSelectedTextRangeAttribute), CFGetTypeID(rv) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(rv as! AXValue, .cfRange, &range) { caret = range.location }
        }
        let ns = value as NSString
        let safe = max(0, min(caret, ns.length))
        let para = ns.paragraphRange(for: NSRange(location: safe == ns.length && safe > 0 ? safe - 1 : safe, length: 0))
        let text = ns.substring(with: para).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(1500))
    }

    /// Title of the focused window of an app (browsers put the tab title here).
    static func focusedWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        guard let win = element(app, kAXFocusedWindowAttribute) else { return nil }
        return string(win, kAXTitleAttribute)
    }

    /// Chromium and Electron apps build their accessibility tree only when asked.
    static func enableAppAccessibility(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        // Chromium/Electron build their accessibility tree only when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
}
#endif
