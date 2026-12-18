#if canImport(AppKit)
import AppKit
import PointerCore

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
    private var currentApp: (name: String, bundleId: String, pid: pid_t)?
    private var currentWindowTitle = ""
    private let minGap: TimeInterval = 8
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
    }

    private var now: Double { Date().timeIntervalSince1970 * 1000 }

    func start() {
        guard !running else { return }
        running = true
        let mouse = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.onMove()
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] e in
            // Let the app update its selection first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self?.onMouseUp(clicks: e.clickCount) }
        }
        let keys = NSEvent.addGlobalMonitorForEvents(matching: [.keyUp]) { [weak self] _ in
            self?.onKeyUp()
        }
        monitors = [mouse, up, keys].compactMap { $0 }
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
        currentApp = (app.localizedName ?? "앱", app.bundleIdentifier ?? "unknown", app.processIdentifier)
        if appAllowed { AX.enableAppAccessibility(pid: app.processIdentifier) }
    }

    private func onMove() {
        guard appAllowed, Date().timeIntervalSince(lastMove) > 0.08 else { return }
        lastMove = Date()
        character.noteActivity()
        let p = NSEvent.mouseLocation
        if overlay.isShowing { return } // don't read our own bubble or nag while it is up
        let block = AX.block(at: AX.axPoint(fromCocoa: p))
        handle(detector.move(x: p.x, y: p.y, t: now, block: block))
    }

    private func onMouseUp(clicks: Int) {
        guard appAllowed else { return }
        character.noteActivity()
        guard let sel = AX.selectedText(), !AX.isEditable(sel.element) else { return }
        let text = Privacy.clean(sel.text)
        handle(detector.select(text, t: now, block: AX.block(at: AX.axPoint(fromCocoa: NSEvent.mouseLocation))))
    }

    private func onKeyUp() {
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
        // While a bubble is open it stays put (until ×), so don't start another request.
        guard let trigger, running, !inFlight, !overlay.isShowing, Date().timeIntervalSince(lastShown) >= minGap,
              let app = currentApp else { return }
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
            do {
                let r = try await client.infer(body)
                self.lastError = nil
                let f = DateFormatter()
                f.timeStyle = .short
                self.lastResult = "\(f.string(from: Date())) " +
                    (r.show ? "말풍선: \(r.title)" : "지금은 띄울 내용이 없다고 판단했어요")
                if r.show, self.running {
                    self.lastShown = Date()
                    // Anchor to where the user was when the behavior was detected (where the dot appeared).
                    self.overlay.show(r, at: cursor) { question, history in
                        try await client.ask(AskRequest(context: body, bubble: r, history: history, question: question))
                    }
                }
            } catch PointerClientError.http(401) {
                self.lastError = "접속 토큰이 맞지 않아요."
                self.character.showError()
            } catch PointerClientError.http(429) {
                self.lastError = "요청이 많아 잠시 쉬고 있어요."
            } catch {
                self.lastError = "서버에 연결하지 못했어요."
                self.character.showError()
            }
            self.onStatusChange?()
        }
    }
}
#endif
