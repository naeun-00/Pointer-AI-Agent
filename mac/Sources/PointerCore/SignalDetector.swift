import Foundation

/// Turns raw cursor, selection, edit and window events into behavioral signals.
/// Pure logic: no AppKit, time is passed in (milliseconds), so it is unit tested on any platform.
/// Mirrors extension/content/signals.js so the browser and Mac clients behave alike.
public final class SignalDetector {
    public struct Options: Sendable {
        public var dwellRadius: Double = 28
        public var dwellMs: Double = 1800 // recorded as context
        public var dwellTriggerMs: Double = 6000 // asks the model on its own
        public var dwellMinChars = 30 // shorter text (labels, menus) is never worth a bubble on its own
        public var settleMs: Double = 600 // hover this long to "visit" a block
        public var selectionWindowMs: Double = 90_000
        public var selectionRepeats = 2
        public var compareWindowMs: Double = 60_000
        public var compareSwitches = 4
        public var windowCompareWindowMs: Double = 90_000
        public var windowCompareSwitches = 4
        public var editPauseMs: Double = 1500
        public var editWindowMs: Double = 180_000
        public var editVersions = 3
        public var bufferMs: Double = 120_000
        public var maxBuffer = 8
        public init() {}
    }

    public let o: Options
    private var buffer: [(at: Double, signal: Signal)] = []
    private var anchor: (x: Double, y: Double, t: Double, block: Block?, fired: Bool)?
    private var visits: [(id: String, text: String, t: Double)] = []
    private var hover: (id: String, t: Double)?
    private var selections: [(text: String, t: Double)] = []
    private var fields: [String: Field] = [:]
    private var fired: [String: Double] = [:]
    private var windowVisits: [(id: String, t: Double)] = []
    private var windowTitles: [String: String] = [:]
    private var windowExcerpt: [String: String] = [:]
    private var currentWindow: String?

    private struct Field {
        var versions: [(text: String, t: Double)] = []
        var pending: (text: String, t: Double)?
        var label: String?
    }

    public init(options: Options = Options()) {
        o = options
    }

    // MARK: - helpers

    private func record(_ s: Signal, _ t: Double, trigger: Bool) -> Trigger? {
        buffer.append((t, s))
        trim(t)
        return trigger ? Trigger(signal: s, context: context(at: t)) : nil
    }

    private func trim(_ t: Double) {
        buffer = Array(buffer.filter { t - $0.at <= o.bufferMs }.suffix(o.maxBuffer))
    }

    private func once(_ key: String, _ t: Double, cool: Double) -> Bool {
        if let prev = fired[key], t - prev < cool { return false }
        fired[key] = t
        return true
    }

    /// Recent signals, oldest first.
    public func context(at t: Double) -> [Signal] {
        trim(t)
        return buffer.map(\.signal)
    }

    /// Text the user last engaged with in a window (used as its excerpt).
    public func excerpt(forWindow id: String) -> String? { windowExcerpt[id] }

    // MARK: - cursor

    /// Cursor moved to (x, y). `block` is the readable text under it, if any.
    public func move(x: Double, y: Double, t: Double, block: Block?) -> Trigger? {
        var result: Trigger?
        if var a = anchor,
           hypot(x - a.x, y - a.y) <= o.dwellRadius,
           !(block != nil && a.block != nil && block!.id != a.block!.id)
        {
            // Reading the text under the cursor sometimes fails for a moment; keep the dwell going,
            // and pick up the block if the dwell started before it could be read.
            if a.block == nil, let b = block {
                a.block = b
                anchor = a
            }
            result = tick(t)
        } else {
            closeDwell(t)
            anchor = (x, y, t, block, false)
        }

        if let b = block {
            if hover?.id != b.id {
                hover = (b.id, t)
            } else if let h = hover, t - h.t >= o.settleMs {
                hover = (b.id, .infinity) // count each settle once
                result = result ?? visit(b, t: t)
            }
        } else {
            hover = nil
        }
        return result
    }

    /// Call on a timer so a motionless cursor still produces a dwell.
    public func tick(_ t: Double) -> Trigger? {
        guard var a = anchor, let b = a.block, !a.fired, t - a.t >= o.dwellTriggerMs else { return nil }
        a.fired = true
        anchor = a
        guard b.text.count >= o.dwellMinChars, once("dwell:\(b.id)", t, cool: 180_000) else { return nil }
        noteExcerpt(b.text)
        return record(.dwell(text: b.text, durationMs: Int(t - a.t)), t, trigger: true)
    }

    private func closeDwell(_ t: Double) {
        guard let a = anchor, let b = a.block, !a.fired, t - a.t >= o.dwellMs else { return }
        noteExcerpt(b.text)
        _ = record(.dwell(text: b.text, durationMs: Int(t - a.t)), t, trigger: false)
    }

    private func noteExcerpt(_ text: String) {
        if let w = currentWindow { windowExcerpt[w] = text }
    }

    /// A block was visited (hover settled, or a selection was made in it).
    public func visit(_ block: Block, t: Double) -> Trigger? {
        noteExcerpt(block.text)
        if let last = visits.last, last.id == block.id {
            visits[visits.count - 1].t = t
            return nil
        }
        visits.append((block.id, block.text, t))
        visits = Array(visits.filter { t - $0.t <= o.compareWindowMs }.suffix(8))
        let tail = Self.twoIdTail(visits.map(\.id))
        let tailVisits = Array(visits.suffix(tail.count))
        let switches = Self.alternations(tail)
        guard switches >= o.compareSwitches else { return nil }
        let key = "compare:" + Set(tail).sorted().joined(separator: "|")
        guard once(key, t, cool: 120_000) else { return nil }
        let a = tailVisits[0]
        guard let b = tailVisits.first(where: { $0.id != a.id }) else { return nil }
        visits = []
        return record(.compare(a: a.text, b: b.text, switches: switches), t, trigger: true)
    }

    // MARK: - selection

    /// Selections only repeat within one app: switching apps starts over.
    public func clearSelections() { selections = [] }

    public func select(_ text: String, t: Double, block: Block? = nil) -> Trigger? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 2 else { return nil }
        var result = block.flatMap { visit($0, t: t) }
        noteExcerpt(s)
        selections = selections.filter { t - $0.t <= o.selectionWindowMs }
        selections.append((s, t))
        let same = selections.filter { Self.similar($0.text, s) }
        if same.count >= o.selectionRepeats {
            let longest = same.max(by: { $0.text.count < $1.text.count })!.text
            if once("sel:" + String(longest.prefix(40)), t, cool: 120_000) {
                selections.removeAll { Self.similar($0.text, s) }
                result = record(.repeatedSelection(text: longest, count: same.count), t, trigger: true)
            }
        }
        return result
    }

    // MARK: - edits

    /// A text field's value changed. Versions are snapshotted when typing pauses.
    public func edit(field id: String, value: String, t: Double, label: String? = nil) {
        var f = fields[id] ?? Field()
        f.pending = (value, t)
        if label != nil { f.label = label }
        fields[id] = f
    }

    /// Commit paused edits; call on a timer, and with `force` when focus leaves a field.
    public func flushEdits(_ t: Double, force: Bool = false) -> Trigger? {
        for id in fields.keys.sorted() {
            guard var f = fields[id], let p = f.pending, force || t - p.t >= o.editPauseMs else { continue }
            f.pending = nil
            defer { fields[id] = f }
            let text = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || f.versions.last?.text == text { continue }
            if let prev = f.versions.last, text.hasPrefix(prev.text) {
                f.versions[f.versions.count - 1] = (text, t) // kept typing: same version
                continue
            }
            f.versions.append((text, t))
            f.versions = Array(f.versions.filter { t - $0.t <= o.editWindowMs }.suffix(5))
            if f.versions.count >= o.editVersions, once("edit:\(id)", t, cool: 90_000) {
                let versions = f.versions.map(\.text)
                f.versions = Array(f.versions.suffix(1))
                return record(.repeatedEdit(versions: versions, fieldLabel: f.label), t, trigger: true)
            }
        }
        return nil
    }

    // MARK: - windows (apps, documents, browser tabs)

    /// The frontmost window changed. `id` should be stable per window/tab (e.g. app + window title).
    public func focusWindow(id: String, title: String, t: Double) -> Trigger? {
        currentWindow = id
        windowTitles[id] = title
        if windowVisits.last?.id == id { return nil }
        windowVisits.append((id, t))
        windowVisits = Array(windowVisits.filter { t - $0.t <= o.windowCompareWindowMs }.suffix(10))
        let tail = Self.twoIdTail(windowVisits.map(\.id))
        let switches = Self.alternations(tail)
        guard switches >= o.windowCompareSwitches else { return nil }
        let ids = Array(Set(tail)).sorted()
        guard ids.count == 2, once("win:" + ids.joined(separator: "|"), t, cool: 120_000) else { return nil }
        windowVisits = []
        let a = tail[0]
        let b = ids.first { $0 != a }!
        let ref = { (w: String) in Signal.WindowRef(title: self.windowTitles[w] ?? "", excerpt: self.windowExcerpt[w]) }
        return record(.windowCompare(a: ref(a), b: ref(b), switches: switches), t, trigger: true)
    }

    /// Forget everything (called when the toggle is turned off).
    public func reset() {
        buffer = []; anchor = nil; visits = []; hover = nil; selections = []
        fields = [:]; windowVisits = []; windowTitles = [:]; windowExcerpt = [:]; currentWindow = nil
    }

    // MARK: - static helpers

    /// Longest suffix of `ids` that involves at most two distinct ids.
    static func twoIdTail(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var start = ids.count
        for i in stride(from: ids.count - 1, through: 0, by: -1) {
            seen.insert(ids[i])
            if seen.count > 2 { break }
            start = i
        }
        return Array(ids[start...])
    }

    static func alternations(_ ids: [String]) -> Int {
        guard Set(ids).count == 2 else { return 0 }
        return zip(ids, ids.dropFirst()).filter { $0 != $1 }.count
    }

    private static let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: separators).filter { !$0.isEmpty })
    }

    private static func bigrams(_ s: String) -> Set<String> {
        let chars = Array(s.lowercased().unicodeScalars.filter { !separators.contains($0) }.map(Character.init))
        guard chars.count >= 2 else { return [] }
        return Set((0 ..< chars.count - 1).map { String(chars[$0 ... $0 + 1]) })
    }

    /// Same passage? Containment, word overlap, or (for Korean particles) character-bigram overlap.
    public static func similar(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b || a.contains(b) || b.contains(a) { return true }
        let wa = words(a), wb = words(b)
        if !wa.isEmpty, !wb.isEmpty,
           Double(wa.intersection(wb).count) / Double(min(wa.count, wb.count)) >= 0.6 { return true }
        let ba = bigrams(a), bb = bigrams(b)
        guard ba.count >= 2, bb.count >= 2 else { return false }
        return Double(ba.intersection(bb).count) / Double(min(ba.count, bb.count)) >= 0.7
    }

    /// Keep only the part of each version that changed, plus some context around it.
    public static func focusVersions(_ versions: [String], context: Int = 150) -> [String] {
        let arrays = versions.map { Array($0) }
        guard let minLen = arrays.map(\.count).min() else { return [] }
        var pre = 0
        while pre < minLen, arrays.allSatisfy({ $0[pre] == arrays[0][pre] }) { pre += 1 }
        var suf = 0
        while suf < minLen - pre,
              arrays.allSatisfy({ $0[$0.count - 1 - suf] == arrays[0][arrays[0].count - 1 - suf] }) { suf += 1 }
        let from = max(0, pre - context)
        return arrays.map { a in
            let to = min(a.count, a.count - suf + context)
            return Privacy.clean(String(a[from ..< max(from, to)]), max: 800)
        }
    }
}
