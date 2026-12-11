import AppKit
import SwiftUI

@MainActor
public final class FloatingWindowController: NSObject, NSWindowDelegate {
    public let panel: FloatingPanel
    private let appState: AppState
    private var expandedFrame: NSRect
    private var normalFrame: NSRect
    private var isAnimatingFrame = false
    nonisolated(unsafe) private var localKeyMonitor: Any?

    public init(appState: AppState) {
        self.appState = appState
        let initialFrame = appState.settings.savedWindowFrame ?? Self.defaultFrame()
        self.expandedFrame = initialFrame
        self.normalFrame = initialFrame
        self.panel = FloatingPanel(contentRect: initialFrame)
        super.init()

        self.panel.delegate = self
        let rootView = FloatingRootView()
            .environmentObject(appState)
            .environmentObject(appState.settings)

        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        self.panel.contentView = hosting
        applyWindowSettings()
        installLocalKeyMonitor()
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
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
            if chars == "\\" && !flags.contains(.shift) {
                self.toggleZoom()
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
        panel.level = settings.isPinned ? .floating : .normal
        panel.alphaValue = appState.isCollapsed ? 0.96 : CGFloat(settings.windowOpacity)
        // Always keep canJoinAllSpaces + fullScreenAuxiliary so calling the panel never jumps Spaces
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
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

        let clamped = clampFrameToScreen(expandedFrame)
        panel.setFrame(clamped, display: true)
        applyWindowSettings()
        appState.reloadActiveLiveNoteIfModifiedExternally()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        focusEditor()
    }

    public func hidePanel() {
        if !appState.isCollapsed {
            expandedFrame = panel.frame
            if !appState.isZoomed {
                normalFrame = expandedFrame
                appState.settings.savedWindowFrame = expandedFrame
            }
        }
        appState.flushLiveNoteSync()
        panel.orderOut(nil)
        // Hiding the accessory app lets macOS hand focus cleanly to the topmost window in the current Space
        if NSApp.isActive {
            NSApp.hide(nil)
        }
    }

    // MARK: - Zoom Toggle (Normal <-> Enlarged)

    public func toggleZoom() {
        if appState.isCollapsed {
            expandFromEdge(focusEditor: true)
        }
        let screen = panel.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let targetFrame: NSRect
        if appState.isZoomed {
            targetFrame = clampFrameToScreen(normalFrame)
            appState.isZoomed = false
        } else {
            normalFrame = panel.frame
            appState.settings.savedWindowFrame = normalFrame
            let zoomedWidth = min(max(visible.width * 0.52, 680), visible.width - 40)
            let zoomedHeight = min(max(visible.height * 0.78, 640), visible.height - 40)
            let rawX = normalFrame.midX - zoomedWidth / 2
            let rawY = normalFrame.midY - zoomedHeight / 2
            let clampedX = min(max(rawX, visible.minX + 16), visible.maxX - zoomedWidth - 16)
            let clampedY = min(max(rawY, visible.minY + 16), visible.maxY - zoomedHeight - 16)
            targetFrame = NSRect(x: clampedX, y: clampedY, width: zoomedWidth, height: zoomedHeight)
            appState.isZoomed = true
        }

        expandedFrame = targetFrame
        isAnimatingFrame = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isAnimatingFrame = false
                self.panel.invalidateShadow()
                self.focusEditor()
            }
        })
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
                // Drop key window status without activating any other app, so the user's current window stays unchanged
                self.panel.makeFirstResponder(nil)
                if self.panel.isKeyWindow {
                    self.panel.orderOut(nil)
                    self.panel.orderFront(nil)
                }
            }
        })
    }

    public func expandFromEdge(focusEditor shouldFocus: Bool) {
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        if !panel.isVisible {
            panel.orderFront(nil)
        }
        let target = clampFrameToScreen(expandedFrame)

        isAnimatingFrame = true
        appState.isCollapsed = false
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
                    NSApp.activate(ignoringOtherApps: true)
                    self.focusEditor()
                }
            }
        })
    }

    public func focusEditor() {
        NotificationCenter.default.post(name: .focusObsidianFloatEditor, object: nil)
    }

    // MARK: - NSWindowDelegate

    public func windowDidMove(_ notification: Notification) {
        guard !isAnimatingFrame, !appState.isCollapsed else { return }
        expandedFrame = panel.frame
        if !appState.isZoomed {
            normalFrame = expandedFrame
            appState.settings.savedWindowFrame = expandedFrame
        }
    }

    public func windowDidResize(_ notification: Notification) {
        guard !isAnimatingFrame, !appState.isCollapsed else { return }
        expandedFrame = panel.frame
        if !appState.isZoomed {
            normalFrame = expandedFrame
            appState.settings.savedWindowFrame = expandedFrame
        }
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        appState.reloadActiveLiveNoteIfModifiedExternally()
    }

    public func windowDidResignKey(_ notification: Notification) {
        appState.flushLiveNoteSync()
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
