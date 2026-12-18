#if canImport(AppKit)
import AppKit
import OSLog
import PointerCore

/// Detection diagnostics. Never logs text, only kinds, lengths and timings:
/// `log show --last 10m --info --predicate 'subsystem == "ai.pointer.mac"'`
private let trace = Logger(subsystem: "ai.pointer.mac", category: "tracker")

/// Watches the cursor, selections, text edits and window switches across all apps
/// while the toggle is on, and asks the server when a signal is strong enough.
final class Tracker {
    private let settings: Settings
    private let overlay: Overlay
    private let character: CharacterModel
    private let detector = SignalDetector()
    private var monitors: [Any] = []
    private var timer: Timer?
    private var lastMove = Date.distantPast
    private var inFlight = false
    private var lastShown = Date.distantPast
    private var lastWindowPoll = Date.distantPast
    private var lastFocusedField: String?
    private var lastBlockId: String?
    /// Where the last press started, and the readable text there, to recognize drags over text.
    private var pressStart: (point: NSPoint, block: Block?)?
    private var lastMouseUp = Date.distantPast
    private var currentApp: (name: String, bundleId: String, pid: pid_t)?
    private var currentWindowTitle = ""
    // When a bubble may appear. Pointer should show up when the user is stuck, not while they are
    // simply reading, typing or finding their way around, so a few quiet periods apply.
    private let minGap: TimeInterval = 20          // between bubbles
    private let dismissCooldown: TimeInterval = 120 // in an app after the user closes a bubble with ×
    private let typingQuiet: TimeInterval = 4      // after the last key press, for dwell and selection
    private let appSwitchQuiet: TimeInterval = 6   // after switching apps, for dwell
    /// Design tools: resting on a layer or a canvas is work, not reading.
    private let noDwellApps: Set<String> = ["com.figma.Desktop", "com.bohemiancoding.sketch3", "com.adobe.illustrator",
                                            "com.adobe.Photoshop", "com.adobe.InDesign", "com.apple.FinalCut", "com.adobe.xd"]
    private var lastKey = Date.distantPast
    private var lastAppSwitch = Date.distantPast
    private var dismissedAt: [String: Date] = [:]
    private(set) var running = false
    /// Last error from the server, shown in the menu.
    private(set) var lastError: String?
    /// What happened on the last request, shown in the menu to make behavior visible.
    private(set) var lastResult: String?
    var onStatusChange: (() -> Void)?

    init(settings: Settings, overlay: Overlay, character: CharacterModel) {
        self.settings = settings
        self.overlay = overlay
        self.character = character
        overlay.onDismiss = { [weak self] in
            guard let self, let app = self.currentApp else { return }
            self.dismissedAt[app.bundleId] = Date()
        }
    }

    private var now: Double { Date().timeIntervalSince1970 * 1000 }

    func start() {
        guard !running else { return }
        running = true
        trace.notice("start trusted=\(AX.isTrusted, privacy: .public)")
        let mouse = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.onMove()
        }
        let down = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            self?.onMouseDown()
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] e in
            // Let the app update its selection first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self?.onMouseUp(clicks: e.clickCount) }
        }
        let keys = NSEvent.addGlobalMonitorForEvents(matching: [.keyUp]) { [weak self] _ in
            self?.onKeyUp()
        }
        monitors = [mouse, down, up, keys].compactMap { $0 }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let app = NSWorkspace.shared.frontmostApplication { noteApp(app) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.onTick() }
    }

    func stop() {
        guard running else { return }
        running = false
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        timer?.invalidate()
        timer = nil
        detector.reset() // forget everything when turned off
        overlay.hide()
        overlay.thinking(false, at: .zero)
        character.reset()
    }

    // MARK: - events

    private var appAllowed: Bool {
        guard let app = currentApp else { return false }
        return !settings.isExcluded(bundleId: app.bundleId)
    }

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        noteApp(app)
        pollWindow(force: true)
    }

    private func noteApp(_ app: NSRunningApplication) {
        if currentApp?.bundleId != app.bundleIdentifier {
            lastAppSwitch = Date()
            detector.clearSelections() // a "repeat" has to be in the same app
        }
        currentApp = (app.localizedName ?? "앱", app.bundleIdentifier ?? "unknown", app.processIdentifier)
        if appAllowed { AX.enableAppAccessibility(pid: app.processIdentifier) }
    }

    private func onMove() {
        guard appAllowed, Date().timeIntervalSince(lastMove) > 0.08 else { return }
        lastMove = Date()
        character.noteActivity()
        let p = NSEvent.mouseLocation
        if overlay.bubbleContains(p) { return } // don't read our own bubble
        let block = AX.block(at: AX.axPoint(fromCocoa: p))
        if block?.id != lastBlockId {
            lastBlockId = block?.id
            trace.info("block \(block == nil ? "none" : "len=\(block!.text.count)", privacy: .public) app=\(self.currentApp?.bundleId ?? "-", privacy: .public)")
        }
        handle(detector.move(x: p.x, y: p.y, t: now, block: block))
    }

    private func onMouseDown() {
        guard appAllowed else { return }
        let p = NSEvent.mouseLocation
        pressStart = overlay.bubbleContains(p) ? nil : (p, AX.block(at: AX.axPoint(fromCocoa: p)))
    }

    private func onMouseUp(clicks: Int) {
        guard appAllowed else { return }
        character.noteActivity()
        if overlay.bubbleContains(NSEvent.mouseLocation) { return }
        // One click can arrive twice from the global monitor; handle it once.
        if Date().timeIntervalSince(lastMouseUp) < 0.03 { return }
        lastMouseUp = Date()
        let press = pressStart
        pressStart = nil
        guard let sel = AX.selectedText(pid: currentApp?.pid) else {
            // Some apps don't expose their selection. A drag across readable text still tells us
            // which passage the user marked, so count that passage as the selection.
            let p = NSEvent.mouseLocation
            // The drag has to start and end on the same passage (not a window move or a scroll).
            if let press, hypot(p.x - press.point.x, p.y - press.point.y) > 12,
               let block = press.block, AX.block(at: AX.axPoint(fromCocoa: p))?.id == block.id {
                trace.info("drag over text len=\(block.text.count, privacy: .public) (selection not readable)")
                handle(detector.select(block.text, t: now, block: block))
            } else {
                trace.info("mouseUp: no selection readable app=\(self.currentApp?.bundleId ?? "-", privacy: .public)")
            }
            return
        }
        guard !AX.isEditable(sel.element) else {
            trace.info("mouseUp: selection is in an editable field, skipped")
            return
        }
        let text = Privacy.clean(sel.text)
        trace.info("selection len=\(text.count, privacy: .public)")
        handle(detector.select(text, t: now, block: AX.block(at: AX.axPoint(fromCocoa: NSEvent.mouseLocation))))
    }

    private func onKeyUp() {
        lastKey = Date()
        guard appAllowed else { return }
        character.noteActivity()
        guard let el = AX.focusedElement() else { return }
        let id = AX.id(el)
        if let prev = lastFocusedField, prev != id { handle(detector.flushEdits(now, force: true)) }
        guard let para = AX.editedParagraph(el) else { return }
        lastFocusedField = id
        detector.edit(field: id, value: para, t: now, label: AX.label(of: el).map { Privacy.clean($0, max: 120) })
    }

    private func onTick() {
        pollWindow(force: false)
        guard appAllowed else { return }
        let t = now
        handle(detector.tick(t) ?? detector.flushEdits(t))
    }

    /// Browser tab switches change the window title without an app switch, so poll it.
    private func pollWindow(force: Bool) {
        guard force || Date().timeIntervalSince(lastWindowPoll) >= 0.5, let app = currentApp, appAllowed else { return }
        lastWindowPoll = Date()
        let title = AX.focusedWindowTitle(pid: app.pid) ?? ""
        currentWindowTitle = title
        let id = "\(app.bundleId)|\(title)"
        let label = title.isEmpty ? app.name : "\(app.name) — \(title)"
        handle(detector.focusWindow(id: id, title: Privacy.clean(label, max: 280), t: now))
    }

    // MARK: - inference

    private func handle(_ trigger: Trigger?) {
        guard let trigger else { return }
        trace.notice("trigger \(trigger.signal.kind, privacy: .public)")
        // A bubble the user is using (typing a question) stays; an untouched one is replaced.
        guard running, let app = currentApp else { return }
        if inFlight { trace.notice("skip: request in flight"); return }
        if overlay.isEngaged { trace.notice("skip: user is using the bubble"); return }
        if Date().timeIntervalSince(lastShown) < minGap { trace.notice("skip: too soon after last bubble"); return }
        let kind = trigger.signal.kind
        if let d = dismissedAt[app.bundleId], Date().timeIntervalSince(d) < dismissCooldown {
            trace.notice("skip: closed recently in this app"); return
        }
        if kind == "dwell" || kind == "repeated_selection", Date().timeIntervalSince(lastKey) < typingQuiet {
            trace.notice("skip: user is typing"); return
        }
        if kind == "dwell" {
            if noDwellApps.contains(app.bundleId) { trace.notice("skip: dwell in a design tool"); return }
            if Date().timeIntervalSince(lastAppSwitch) < appSwitchQuiet { trace.notice("skip: just switched apps"); return }
        }
        guard let client = settings.client else {
            lastError = "설정에서 서버 주소와 접속 토큰을 입력해 주세요."
            onStatusChange?()
            return
        }
        inFlight = true
        let cursor = NSEvent.mouseLocation
        overlay.thinking(true, at: cursor)
        character.setLoading(true)
        let body = InferRequest(appName: app.name, bundleId: app.bundleId, windowTitle: currentWindowTitle,
                                locale: Locale.preferredLanguages.first ?? "ko", signals: trigger.context)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.inFlight = false
                self.overlay.thinking(false, at: cursor)
                self.character.setLoading(false)
            }
            let started = Date()
            do {
                let r = try await client.infer(body)
                trace.notice("infer show=\(r.show, privacy: .public) kind=\(r.kind, privacy: .public) ms=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)")
                self.lastError = nil
                let f = DateFormatter()
                f.timeStyle = .short
                self.lastResult = "\(f.string(from: Date())) " +
                    (r.show ? "말풍선: \(r.title)" : "지금은 띄울 내용이 없다고 판단했어요")
                if r.show, self.running {
                    self.lastShown = Date()
                    // Anchor to where the user was when the behavior was detected (where the dot appeared).
                    let entry = HistoryEntry(source: body.page.title, kind: r.kind, title: r.title,
                                             body: r.body, suggestions: r.suggestions)
                    HistoryStore.shared.add(entry)
                    self.overlay.show(r, at: cursor, ask: { question, history in
                        try await client.ask(AskRequest(context: body, bubble: r, history: history, question: question))
                    }, onAnswer: { turn in
                        HistoryStore.shared.addTurn(HistoryTurn(question: turn.question, answer: turn.answer), to: entry.id)
                    })
                }
            } catch PointerClientError.http(401) {
                self.lastError = "접속 토큰이 맞지 않아요."
                self.character.showError()
            } catch PointerClientError.http(429) {
                self.lastError = "요청이 많아 잠시 쉬고 있어요."
            } catch {
                trace.error("infer failed: \(String(describing: error), privacy: .public)")
                self.lastError = "서버에 연결하지 못했어요."
                self.character.showError()
            }
            self.onStatusChange?()
        }
    }
}
#endif
