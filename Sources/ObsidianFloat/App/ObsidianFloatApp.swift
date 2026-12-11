import SwiftUI
import AppKit
import ObsidianFloatCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let sharedDelegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = sharedDelegate
        app.run()
    }

    private var appState: AppState!
    private var windowController: FloatingWindowController!
    private let hotkeyService = GlobalHotkeyService()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()

        let state = AppState()
        self.appState = state
        self.windowController = FloatingWindowController(appState: state)

        state.onWindowSettingsChanged = { [weak self] in
            self?.windowController.applyWindowSettings()
        }
        state.onHotkeyChanged = { [weak self] in
            self?.registerGlobalHotkey()
        }
        state.onCollapseHotkeyChanged = { [weak self] in
            self?.registerCollapseHotkey()
        }
        state.onToggleWindowRequested = { [weak self] in
            self?.windowController.toggleVisible()
        }
        state.onToggleCollapseRequested = { [weak self] in
            self?.windowController.toggleCollapsed()
        }
        state.onToggleZoomRequested = { [weak self] in
            self?.windowController.toggleZoom()
        }
        state.onHideWindowRequested = { [weak self] in
            self?.windowController.hidePanel()
        }
        state.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsWindow()
        }

        setupStatusItem()
        registerGlobalHotkey()
        registerCollapseHotkey()

        windowController.showAndFocus()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.flushLiveNoteSync()
        hotkeyService.unregister()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURL(url)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "obsidianfloat" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            if let value = item.value {
                params[item.name] = value
            }
        }

        let action = (url.host ?? "").lowercased()
        switch action {
        case "sync-config", "configure":
            let prependTS: Bool? = params["prependTimestamp"].map { $0 == "1" || $0.lowercased() == "true" }
            appState.applySyncedConfig(
                vaultPath: params["vault"],
                inboxPath: params["inbox"],
                heading: params["heading"],
                attachmentFolder: params["attachmentFolder"],
                prependTimestamp: prependTS,
                timestampFormat: params["timestampFormat"]
            )
            if params["silent"] != "1" {
                windowController.showAndFocus()
            }
        case "open":
            if let vp = params["vault"], !vp.isEmpty {
                appState.selectVault(path: vp)
            }
            if let file = params["file"], !file.isEmpty {
                appState.openLiveNote(relativePath: file)
            }
            windowController.showAndFocus()
        case "capture":
            if let vp = params["vault"], !vp.isEmpty {
                appState.selectVault(path: vp)
            }
            appState.switchMode(to: .quickCapture)
            windowController.showAndFocus()
        case "toggle":
            windowController.toggleVisible()
        default:
            windowController.showAndFocus()
        }
    }

    private func registerGlobalHotkey() {
        let s = appState.settings
        let status = hotkeyService.register(id: 1, keyCode: s.hotkeyKeyCode, modifiers: s.hotkeyModifiers) { [weak self] in
            self?.windowController.toggleVisible()
        }
        if status == noErr {
            appState.hotkeyStatusError = nil
        } else {
            appState.hotkeyStatusError = "快捷键注册失败 (OSStatus \(status))，可能与系统或其它应用冲突"
        }
    }

    private func registerCollapseHotkey() {
        let s = appState.settings
        let status = hotkeyService.register(id: 2, keyCode: s.collapseHotkeyKeyCode, modifiers: s.collapseHotkeyModifiers) { [weak self] in
            guard let self else { return }
            if !self.windowController.panel.isVisible {
                self.windowController.showAndFocus()
            } else {
                self.windowController.toggleCollapsed()
            }
        }
        if status == noErr {
            appState.collapseHotkeyStatusError = nil
        } else {
            appState.collapseHotkeyStatusError = "收起/展开快捷键注册失败 (OSStatus \(status))，可能与系统或其它应用冲突"
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "note.text", accessibilityDescription: "ObsidianFloat")
            img?.isTemplate = true
            button.image = img
        }

        let menu = NSMenu()

        let toggleItem = NSMenuItem(title: "显示 / 隐藏浮窗", action: #selector(menuToggleWindow), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let collapseItem = NSMenuItem(title: "折叠 / 展开边缘条", action: #selector(menuToggleCollapse), keyEquivalent: "")
        collapseItem.target = self
        menu.addItem(collapseItem)

        let zoomItem = NSMenuItem(title: "放大 / 还原浮窗", action: #selector(menuToggleZoom), keyEquivalent: "")
        zoomItem.target = self
        menu.addItem(zoomItem)

        menu.addItem(.separator())

        let quickItem = NSMenuItem(title: "快速追加到今日日记", action: #selector(menuQuickCapture), keyEquivalent: "")
        quickItem.target = self
        menu.addItem(quickItem)

        let liveItem = NSMenuItem(title: "实时编辑今日日记", action: #selector(menuLiveDailyNote), keyEquivalent: "")
        liveItem.target = self
        menu.addItem(liveItem)

        menu.addItem(.separator())

        let prefsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ObsidianFloat", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func menuToggleWindow() {
        windowController.toggleVisible()
    }

    @objc private func menuToggleCollapse() {
        if !windowController.panel.isVisible {
            windowController.showAndFocus()
        } else {
            windowController.toggleCollapsed()
        }
    }

    @objc private func menuToggleZoom() {
        if !windowController.panel.isVisible {
            windowController.showAndFocus()
        }
        windowController.toggleZoom()
    }

    @objc private func menuQuickCapture() {
        appState.switchMode(to: .quickCapture)
        appState.settings.captureTarget = .dailyNote
        windowController.showAndFocus()
    }

    @objc private func menuLiveDailyNote() {
        appState.openDailyNoteInLiveMode()
        windowController.showAndFocus()
    }

    @objc private func openSettingsWindow() {
        if settingsWindow == nil {
            let view = SettingsView()
                .environmentObject(appState)
                .environmentObject(appState.settings)
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.title = "ObsidianFloat 设置"
            win.styleMask = [.titled, .closable]
            win.collectionBehavior = [.moveToActiveSpace]
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            settingsWindow = win
        }
        settingsWindow?.level = .floating
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow {
            settingsWindow = nil
        }
    }

    @objc private func quitApp() {
        appState.flushLiveNoteSync()
        NSApp.terminate(nil)
    }

    private func installEditMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsMenuItem = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)
        appMenu.addItem(.separator())
        let quitMenuItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitMenuItem.target = self
        appMenu.addItem(quitMenuItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
