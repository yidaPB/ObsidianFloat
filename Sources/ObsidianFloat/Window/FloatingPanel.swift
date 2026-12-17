import AppKit

public final class FloatingPanel: NSPanel {
    private struct ResizeEdge: OptionSet {
        let rawValue: Int
        static let left   = ResizeEdge(rawValue: 1 << 0)
        static let right  = ResizeEdge(rawValue: 1 << 1)
        static let top    = ResizeEdge(rawValue: 1 << 2)
        static let bottom = ResizeEdge(rawValue: 1 << 3)
    }

    private let edgeHitThickness: CGFloat = 7
    private let cornerHitSize: CGFloat = 13

    private var activeResizeEdge: ResizeEdge = []
    private var resizeStartMouse: NSPoint = .zero
    private var resizeStartFrame: NSRect = .zero
    private var isShowingResizeCursor = false

    /// Disabled while collapsed into the edge capsule so the non-editable pill never steals key focus or resets IME.
    public var allowsKeyStatus: Bool = true
    public var onWillAcquireKey: (() -> Void)?
    public var onWillResignKey: (() -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        // Only become key when clicking a text input (FloatNSTextView / PanelSearchNSTextField) or explicitly requested,
        // preventing window drags, resizes, or button clicks from stealing key focus and disrupting the active app's IME.
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Window dragging is handled explicitly by WindowDragHandle so it never conflicts with edge resizing
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        animationBehavior = .utilityWindow

        minSize = NSSize(width: 340, height: 280)
    }

    public override var canBecomeKey: Bool { allowsKeyStatus }
    public override var canBecomeMain: Bool { false }

    public func prepareToAcquireKey() {
        if !isKeyWindow {
            onWillAcquireKey?()
        }
    }

    public override func resignKey() {
        if isKeyWindow {
            onWillResignKey?()
        }
        super.resignKey()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "v":
                if sendActionToFirstResponder(#selector(NSText.paste(_:))) { return true }
            case "c":
                if sendActionToFirstResponder(#selector(NSText.copy(_:))) { return true }
            case "x":
                if sendActionToFirstResponder(#selector(NSText.cut(_:))) { return true }
            case "a":
                if sendActionToFirstResponder(#selector(NSText.selectAll(_:))) { return true }
            case "z":
                if sendActionToFirstResponder(Selector(("undo:"))) { return true }
            default:
                break
            }
        } else if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            if sendActionToFirstResponder(Selector(("redo:"))) { return true }
        }
        return false
    }

    private func sendActionToFirstResponder(_ action: Selector) -> Bool {
        var responder: NSResponder? = firstResponder
        while let current = responder {
            if current.responds(to: action) {
                return NSApp.sendAction(action, to: current, from: self)
            }
            responder = current.nextResponder
        }
        return false
    }

    public override func sendEvent(_ event: NSEvent) {
        guard styleMask.contains(.resizable) else {
            if isShowingResizeCursor {
                NSCursor.arrow.set()
                isShowingResizeCursor = false
            }
            activeResizeEdge = []
            super.sendEvent(event)
            return
        }

        switch event.type {
        case .mouseMoved:
            let edge = detectResizeEdge(at: event.locationInWindow)
            if !edge.isEmpty {
                cursor(for: edge).set()
                isShowingResizeCursor = true
            } else if isShowingResizeCursor {
                NSCursor.arrow.set()
                isShowingResizeCursor = false
            }
            super.sendEvent(event)

        case .leftMouseDown:
            let edge = detectResizeEdge(at: event.locationInWindow)
            if !edge.isEmpty {
                activeResizeEdge = edge
                resizeStartMouse = NSEvent.mouseLocation
                resizeStartFrame = frame
                cursor(for: edge).set()
                isShowingResizeCursor = true
                return
            }
            if !isKeyWindow && allowsKeyStatus {
                onWillAcquireKey?()
            }
            super.sendEvent(event)

        case .leftMouseDragged:
            if !activeResizeEdge.isEmpty {
                applyResize(currentMouse: NSEvent.mouseLocation)
                cursor(for: activeResizeEdge).set()
                return
            }
            super.sendEvent(event)

        case .leftMouseUp:
            if !activeResizeEdge.isEmpty {
                activeResizeEdge = []
                let edge = detectResizeEdge(at: event.locationInWindow)
                if edge.isEmpty {
                    NSCursor.arrow.set()
                    isShowingResizeCursor = false
                }
                return
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }

    private func detectResizeEdge(at pt: NSPoint) -> ResizeEdge {
        let w = frame.width
        let h = frame.height
        guard pt.x >= -2 && pt.x <= w + 2 && pt.y >= -2 && pt.y <= h + 2 else {
            return []
        }

        var edge: ResizeEdge = []

        // Generous corner zones first (especially helpful for bottom-left / bottom-right corners)
        let nearLeftCorner = pt.x <= cornerHitSize
        let nearRightCorner = pt.x >= w - cornerHitSize
        let nearBottomCorner = pt.y <= cornerHitSize
        let nearTopCorner = pt.y >= h - cornerHitSize

        if (nearLeftCorner || nearRightCorner) && (nearBottomCorner || nearTopCorner) {
            if nearLeftCorner { edge.insert(.left) }
            if nearRightCorner { edge.insert(.right) }
            if nearBottomCorner { edge.insert(.bottom) }
            if nearTopCorner { edge.insert(.top) }
            return edge
        }

        if pt.x <= edgeHitThickness { edge.insert(.left) }
        if pt.x >= w - edgeHitThickness { edge.insert(.right) }
        if pt.y <= edgeHitThickness { edge.insert(.bottom) }
        if pt.y >= h - edgeHitThickness { edge.insert(.top) }
        return edge
    }

    private func applyResize(currentMouse: NSPoint) {
        let dx = currentMouse.x - resizeStartMouse.x
        let dy = currentMouse.y - resizeStartMouse.y

        var newFrame = resizeStartFrame
        let minW = max(minSize.width, 340)
        let minH = max(minSize.height, 280)

        if activeResizeEdge.contains(.right) {
            newFrame.size.width = max(minW, resizeStartFrame.width + dx)
        }
        if activeResizeEdge.contains(.left) {
            let proposedW = max(minW, resizeStartFrame.width - dx)
            newFrame.origin.x = resizeStartFrame.maxX - proposedW
            newFrame.size.width = proposedW
        }
        if activeResizeEdge.contains(.top) {
            newFrame.size.height = max(minH, resizeStartFrame.height + dy)
        }
        if activeResizeEdge.contains(.bottom) {
            let proposedH = max(minH, resizeStartFrame.height - dy)
            newFrame.origin.y = resizeStartFrame.maxY - proposedH
            newFrame.size.height = proposedH
        }

        setFrame(newFrame, display: true)
    }

    private func cursor(for edge: ResizeEdge) -> NSCursor {
        let isNWSE = (edge.contains(.top) && edge.contains(.left)) || (edge.contains(.bottom) && edge.contains(.right))
        let isNESW = (edge.contains(.top) && edge.contains(.right)) || (edge.contains(.bottom) && edge.contains(.left))

        if isNWSE {
            return Self.diagonalCursor(selectorName: "_windowResizeNorthWestSouthEastCursor")
        }
        if isNESW {
            return Self.diagonalCursor(selectorName: "_windowResizeNorthEastSouthWestCursor")
        }
        if edge.contains(.left) || edge.contains(.right) {
            return .resizeLeftRight
        }
        return .resizeUpDown
    }

    private static func diagonalCursor(selectorName: String) -> NSCursor {
        let sel = NSSelectorFromString(selectorName)
        if NSCursor.responds(to: sel),
           let unmanaged = NSCursor.perform(sel),
           let cursor = unmanaged.takeUnretainedValue() as? NSCursor {
            return cursor
        }
        return .resizeLeftRight
    }
}
