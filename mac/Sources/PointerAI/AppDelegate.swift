#if canImport(AppKit)
import AppKit
import Combine
import SwiftUI

/// Menu bar app: the status item is the on/off toggle (also ⌥⇧P).
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings.shared
    private let overlay = Overlay()
    private let character = CharacterModel()
    private lazy var tracker = Tracker(settings: settings, overlay: overlay, character: character)
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var settingsWindow: NSWindow?
    private let historyWindow = HistoryWindow()
    private var trustTimer: Timer?
    private lazy var togglePanel = TogglePanel(settings: settings, character: character)
    private var enabledSub: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        hotKey = HotKey { [weak self] in self?.toggle() }
        tracker.onStatusChange = { [weak self] in self?.refreshIcon() }
        overlay.onOpenHistory = { [weak self] in self?.openHistory() }
        togglePanel.show()
        if settings.token.isEmpty { openSettings() }
        // The on-screen toggle, the menu and ⌥⇧P all flip `settings.enabled`.
        enabledSub = settings.$enabled.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.apply() }
        apply()
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows the settings window,
    /// so it stays reachable even when the menu bar icon is hidden behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - toggle

    @objc func toggle() {
        settings.enabled.toggle()
    }

    private func apply() {
        if settings.enabled {
            if AX.isTrusted {
                tracker.start()
            } else {
                AX.requestTrust()
                waitForTrust()
            }
        } else {
            tracker.stop()
        }
        refreshIcon()
    }

    /// After the user grants Accessibility access, start without needing a relaunch.
    private func waitForTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self else { return t.invalidate() }
            if AX.isTrusted {
                t.invalidate()
                if self.settings.enabled { self.tracker.start() }
                self.refreshIcon()
            }
        }
    }

    private func refreshIcon() {
        let on = settings.enabled && tracker.running
        let name = on ? "cursorarrow.rays" : "cursorarrow"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Pointer AI")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.title = image == nil ? "P" : "" // never leave the item blank
        statusItem.button?.toolTip = on ? "Pointer AI 켜짐" : "Pointer AI 꺼짐"
        statusItem.button?.appearsDisabled = !on
    }

    // MARK: - menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let toggleItem = NSMenuItem(title: "Pointer AI 켜기", action: #selector(toggle), keyEquivalent: "p")
        toggleItem.keyEquivalentModifierMask = [.option, .shift]
        toggleItem.state = settings.enabled ? .on : .off
        toggleItem.target = self
        menu.addItem(toggleItem)

        if settings.enabled && !AX.isTrusted {
            menu.addItem(.separator())
            let warn = NSMenuItem(title: "손쉬운 사용 권한이 필요해요…", action: #selector(openAX), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
        } else if let err = tracker.lastError, settings.enabled {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: err, action: nil, keyEquivalent: ""))
        } else if let result = tracker.lastResult, settings.enabled {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "최근: \(result)", action: nil, keyEquivalent: ""))
        }

        menu.addItem(.separator())
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
           id != Bundle.main.bundleIdentifier
        {
            let excluded = settings.excludedApps.contains(id)
            let item = NSMenuItem(title: excluded ? "\(app.localizedName ?? id) 다시 포함" : "\(app.localizedName ?? id)에서 끄기",
                                  action: #selector(toggleExclusion(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            menu.addItem(item)
        }
        let historyItem = NSMenuItem(title: "지난 답변 보기…", action: #selector(openHistory), keyEquivalent: "y")
        historyItem.target = self
        menu.addItem(historyItem)
        let settingsItem = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func toggleExclusion(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if let i = settings.excludedApps.firstIndex(of: id) {
            settings.excludedApps.remove(at: i)
        } else {
            settings.excludedApps.append(id)
            overlay.hide()
        }
    }

    @objc private func openAX() { AX.openAccessibilitySettings() }

    @objc func openHistory() { historyWindow.open() }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Pointer AI 설정"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(settings: settings))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
#endif
