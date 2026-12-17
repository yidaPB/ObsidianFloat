import AppKit
import Carbon
import SwiftUI

@MainActor
public final class FloatingWindowController: NSObject, NSWindowDelegate {
    public let panel: FloatingPanel
    private let appState: AppState
    private var expandedFrame: NSRect
    private var isAnimatingFrame = false
    nonisolated(unsafe) private var localKeyMonitor: Any?
    nonisolated(unsafe) private var inputSourceObserver: NSObjectProtocol?

    // Input Source (IME) preservation across .nonactivatingPanel key transitions
    private var externalSnapshotBeforeKey: InputSourceSnapshot?
    private var externalFrontmostPIDBeforeKey: pid_t?
    private var lastPanelSnapshot: InputSourceSnapshot?
    private var isFocusTransitioning = false
    private var transitionGeneration: UInt64 = 0

    public init(appState: AppState) {
        self.appState = appState
        let initialFrame = appState.settings.savedWindowFrame ?? Self.defaultFrame()
        self.expandedFrame = initialFrame
        self.panel = FloatingPanel(contentRect: initialFrame)
        super.init()

        self.panel.delegate = self
        self.panel.onWillAcquireKey = { [weak self] in
            self?.captureExternalInputSourceBeforeKey()
        }
        self.panel.onWillResignKey = { [weak self] in
            self?.capturePanelInputSourceBeforeResign()
        }

        let rootView = FloatingRootView()
            .environmentObject(appState)
            .environmentObject(appState.settings)

        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        self.panel.contentView = hosting
        applyWindowSettings()
        installLocalKeyMonitor()
        installInputSourceObserver()
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let obs = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
    }

    private func installInputSourceObserver() {
        let notifName = NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: notifName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Only record manual user IME switches (e.g. CapsLock / Ctrl+Space) while stable inside the panel
                if self.panel.isKeyWindow && !self.isFocusTransitioning {
                    self.lastPanelSnapshot = InputSourceManager.current()
                }
            }
        }
    }

    private func captureExternalInputSourceBeforeKey() {
        guard !panel.isKeyWindow else { return }
        externalSnapshotBeforeKey = InputSourceManager.current()
        externalFrontmostPIDBeforeKey = NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private func capturePanelInputSourceBeforeResign() {
        if !isFocusTransitioning, let cur = InputSourceManager.current() {
            lastPanelSnapshot = cur
        }
        beginFocusTransitionWindow()
    }

    private func beginFocusTransitionWindow() {
        isFocusTransitioning = true
        transitionGeneration &+= 1
        let gen = transitionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.isFocusTransitioning = false
            if self.panel.isKeyWindow {
                self.lastPanelSnapshot = InputSourceManager.current()
            }
        }
    }

    private func installLocalKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command) else { return event }

            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if chars == "," && !flags.contains(.shift) {
                self.appState.onOpenSettingsRequested?()
                return nil
            }
            if chars == "m" && flags.contains(.shift) {
                self.toggleCollapsed()
                return nil
            }
            if chars == "w" && !flags.contains(.shift) {
                self.hidePanel()
                return nil
            }
            if (chars == "o" || chars == "p") && !flags.contains(.shift) && !self.appState.isCollapsed {
                self.appState.showQuickSwitcher.toggle()
                return nil
            }
            return event
        }
    }

    private static func defaultFrame() -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 440
        let height: CGFloat = 500
        let x = visible.maxX - width - 28
        let y = visible.maxY - height - 48
        return NSRect(x: x, y: y, width: width, height: height)
    }

    public func applyWindowSettings() {
        let settings = appState.settings
        panel.level = .floating
        panel.allowsKeyStatus = !appState.isCollapsed
        panel.alphaValue = appState.isCollapsed ? 0.96 : CGFloat(settings.windowOpacity)
        // Always keep canJoinAllSpaces + fullScreenAuxiliary so calling the panel never jumps Spaces
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    public func makePanelKey() {
        guard !appState.isCollapsed else { return }
        panel.allowsKeyStatus = true
        captureExternalInputSourceBeforeKey()
        panel.makeKeyAndOrderFront(nil)
    }

    // MARK: - Show / Hide / Toggle

    public func toggleVisible() {
        if panel.isVisible {
            if appState.isCollapsed {
                expandFromEdge(focusEditor: true)
                return
            }
            hidePanel()
        } else {
            showAndFocus()
        }
    }

    public func showAndFocus() {
        if appState.isCollapsed {
            expandFromEdge(focusEditor: true)
            return
        }

        captureExternalInputSourceBeforeKey()
        let clamped = clampFrameToScreen(expandedFrame)
        panel.setFrame(clamped, display: true)
        appState.isCollapsed = false
        panel.allowsKeyStatus = true
        applyWindowSettings()
        appState.reloadActiveLiveNoteIfModifiedExternally()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        // Keep FloatingPanel genuinely non-activating (do NOT call NSApp.activate) so full-screen Spaces
        // and the frontmost app's HIToolbox TSM Input Method state remain undisturbed.
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        focusEditor()
    }

    public func hidePanel() {
        if !appState.isCollapsed {
            expandedFrame = panel.frame
            appState.settings.savedWindowFrame = expandedFrame
        }
        if panel.isKeyWindow {
            capturePanelInputSourceBeforeResign()
        }
        appState.flushLiveNoteSync()
        panel.orderOut(nil)
        if NSApp.isActive {
            NSApp.hide(nil)
        }
        restoreExternalInputSourceIfNeeded()
    }

    // MARK: - Edge Collapse / Expand

    public func toggleCollapsed() {
        if appState.isCollapsed {
            expandFromEdge(focusEditor: true)
        } else {
            collapseToEdge()
        }
    }

    public func collapseToEdge() {
        guard !appState.isCollapsed else { return }
        if panel.isKeyWindow {
            capturePanelInputSourceBeforeResign()
        }
        let snapshotToKeep = externalSnapshotBeforeKey ?? lastPanelSnapshot ?? InputSourceManager.current()

        appState.flushLiveNoteSync()
        appState.showQuickSwitcher = false
        expandedFrame = panel.frame
        appState.settings.savedWindowFrame = expandedFrame

        let screen = panel.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let onRight = expandedFrame.midX >= visible.midX
        appState.settings.collapsedOnRightEdge = onRight

        let pillWidth: CGFloat = 184
        let pillHeight: CGFloat = 36
        let x = onRight ? (visible.maxX - pillWidth - 10) : (visible.minX + 10)
        let y = min(max(expandedFrame.maxY - pillHeight, visible.minY + 14), visible.maxY - pillHeight - 14)
        let collapsedFrame = NSRect(x: x, y: y, width: pillWidth, height: pillHeight)

        isAnimatingFrame = true
        appState.isCollapsed = true
        panel.allowsKeyStatus = false
        panel.styleMask.remove(.resizable)
        panel.minSize = NSSize(width: 160, height: 36)
        applyWindowSettings()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(collapsedFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isAnimatingFrame = false
                self.panel.invalidateShadow()
                if self.panel.isKeyWindow {
                    self.panel.orderOut(nil)
                    self.panel.orderFront(nil)
                }
                if let snap = snapshotToKeep, snap.isInputMethodMode {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                        InputSourceManager.select(id: snap.id)
                    }
                }
            }
        })
    }

    public func expandFromEdge(focusEditor shouldFocus: Bool) {
        if shouldFocus {
            captureExternalInputSourceBeforeKey()
        }
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        if !panel.isVisible {
            panel.orderFront(nil)
        }
        let target = clampFrameToScreen(expandedFrame)

        isAnimatingFrame = true
        appState.isCollapsed = false
        panel.allowsKeyStatus = true
        panel.styleMask.insert(.resizable)
        panel.minSize = NSSize(width: 340, height: 280)
        applyWindowSettings()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isAnimatingFrame = false
                self.panel.invalidateShadow()
                if shouldFocus {
                    self.panel.makeKeyAndOrderFront(nil)
                    self.focusEditor()
                }
            }
        })
    }

    public func focusEditor() {
        NotificationCenter.default.post(name: .focusObsidianFloatEditor, object: nil)
    }

    // MARK: - NSWindowDelegate & IME Restoration

    public func windowDidMove(_ notification: Notification) {
        guard !isAnimatingFrame, !appState.isCollapsed else { return }
        expandedFrame = panel.frame
        appState.settings.savedWindowFrame = expandedFrame
    }

    public func windowDidResize(_ notification: Notification) {
        guard !isAnimatingFrame, !appState.isCollapsed else { return }
        expandedFrame = panel.frame
        appState.settings.savedWindowFrame = expandedFrame
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        beginFocusTransitionWindow()
        appState.reloadActiveLiveNoteIfModifiedExternally()

        // Choose which input source should be active in ObsidianFloat:
        // 1. If the user currently has a CJK/IME input source (e.g. Simplified Chinese) active right now, keep it.
        // 2. Otherwise (e.g. user clicked a non-editable browser/Finder area that dropped macOS to ABC),
        //    restore the input source ObsidianFloat had when the user last typed in it.
        let desiredSnapshot: InputSourceSnapshot?
        if let ext = externalSnapshotBeforeKey, ext.isInputMethodMode {
            desiredSnapshot = ext
            lastPanelSnapshot = ext
        } else if let last = lastPanelSnapshot {
            desiredSnapshot = last
        } else {
            desiredSnapshot = externalSnapshotBeforeKey ?? InputSourceManager.current()
        }

        let targetID = desiredSnapshot?.id
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isKeyWindow else { return }
            if let responderView = self.panel.firstResponder as? NSView {
                responderView.inputContext?.activate()
            }
            if let targetID {
                InputSourceManager.select(id: targetID)
            }
        }
        if let targetID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.panel.isKeyWindow else { return }
                InputSourceManager.select(id: targetID)
            }
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        appState.flushLiveNoteSync()
        restoreExternalInputSourceIfNeeded()
    }

    private func restoreExternalInputSourceIfNeeded() {
        // Because FloatingPanel is a .nonactivatingPanel, the underlying app never deactivated and never
        // receives kEventAppFrontSwitched when focus returns to it—so HIToolbox may leave it stuck in ABC.
        guard let ext = externalSnapshotBeforeKey, ext.isInputMethodMode else { return }
        let expectedPID = externalFrontmostPIDBeforeKey

        for delay in [0.03, 0.08] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.panel.isKeyWindow else { return }
                if let expectedPID,
                   let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                   currentPID != expectedPID {
                    return
                }
                InputSourceManager.select(id: ext.id)
            }
        }
    }

    private func clampFrameToScreen(_ frame: NSRect) -> NSRect {
        let screens = NSScreen.screens
        let matching = screens.first { $0.visibleFrame.intersects(frame) } ?? NSScreen.main
        guard let visible = matching?.visibleFrame else { return frame }

        var f = frame
        f.size.width = min(max(f.width, 340), visible.width - 20)
        f.size.height = min(max(f.height, 280), visible.height - 20)
        f.origin.x = min(max(f.origin.x, visible.minX + 8), visible.maxX - f.width - 8)
        f.origin.y = min(max(f.origin.y, visible.minY + 8), visible.maxY - f.height - 8)
        return f
    }
}

public extension Notification.Name {
    static let focusObsidianFloatEditor = Notification.Name("ObsidianFloat.FocusEditor")
    static let insertTimestampInEditor = Notification.Name("ObsidianFloat.InsertTimestamp")
}
