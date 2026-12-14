import AppKit
import SwiftUI

public enum AutocompleteTriggerKind: Equatable {
    case wikilink
    case tag
}

public struct AutocompleteMatch: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let insertText: String
    public let kind: AutocompleteTriggerKind

    public init(id: String, title: String, subtitle: String?, insertText: String, kind: AutocompleteTriggerKind) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.insertText = insertText
        self.kind = kind
    }
}

@MainActor
public final class AutocompleteState: ObservableObject {
    @Published public var items: [AutocompleteMatch] = []
    @Published public var selectedIndex: Int = 0
    @Published public var triggerKind: AutocompleteTriggerKind = .wikilink

    public var onSelect: ((AutocompleteMatch) -> Void)?

    public func moveSelection(delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + items.count) % items.count
    }

    public var selectedItem: AutocompleteMatch? {
        guard selectedIndex >= 0 && selectedIndex < items.count else { return nil }
        return items[selectedIndex]
    }
}

struct AutocompleteListView: View {
    @ObservedObject var state: AutocompleteState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: state.triggerKind == .wikilink ? "link" : "number")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(state.triggerKind == .wikilink ? "插入双链笔记" : "插入标签")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("↑↓ 选择 · ↩ 确认")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.top, 5)
            .padding(.bottom, 2)

            Divider().opacity(0.4)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(state.items.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                state.onSelect?(item)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.kind == .wikilink ? "doc.text" : "tag")
                                        .font(.caption)
                                        .foregroundStyle(idx == state.selectedIndex ? Color.white : Color.accentColor)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(1)
                                        if let sub = item.subtitle, !sub.isEmpty {
                                            Text(sub)
                                                .font(.system(size: 10.5))
                                                .opacity(0.7)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(idx == state.selectedIndex ? Color.accentColor : Color.clear)
                                )
                                .foregroundStyle(idx == state.selectedIndex ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .id(item.id)
                        }
                    }
                    .padding(4)
                }
                .onChange(of: state.selectedIndex) { _, _ in
                    if let targetID = state.selectedItem?.id {
                        withAnimation(.easeOut(duration: 0.08)) {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                }
                .onChange(of: state.items) { _, newItems in
                    if let firstID = newItems.first?.id {
                        proxy.scrollTo(firstID, anchor: .top)
                    }
                }
            }
        }
        .frame(width: 270, height: min(CGFloat(state.items.count) * 34 + 34, 210))
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }
}

@MainActor
public final class AutocompleteWindowController {
    private let panel: NSPanel
    public let state = AutocompleteState()

    public var isVisible: Bool { panel.isVisible }

    public init() {
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 270, height: 180),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: AutocompleteListView(state: state))
        panel.contentView = hosting
    }

    public func show(
        items: [AutocompleteMatch],
        kind: AutocompleteTriggerKind,
        caretScreenRect: NSRect,
        parentWindow: NSWindow?,
        onSelect: @escaping (AutocompleteMatch) -> Void
    ) {
        guard !items.isEmpty else {
            hide()
            return
        }
        let itemsChanged = state.items != items || state.triggerKind != kind
        if itemsChanged {
            state.items = items
            state.selectedIndex = 0
            state.triggerKind = kind
        }
        state.onSelect = onSelect

        let height = min(CGFloat(items.count) * 34 + 34, 210)
        let width: CGFloat = 270
        let screenVisible = parentWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var originX = caretScreenRect.minX
        var originY = caretScreenRect.minY - height - 4
        if originY < screenVisible.minY + 8 {
            originY = caretScreenRect.maxY + 4
        }
        if originX + width > screenVisible.maxX - 8 {
            originX = screenVisible.maxX - width - 8
        }
        if originX < screenVisible.minX + 8 {
            originX = screenVisible.minX + 8
        }

        let targetFrame = NSRect(x: originX, y: originY, width: width, height: height)
        if let parent = parentWindow {
            let minLevel = NSWindow.Level.popUpMenu.rawValue
            let aboveParent = parent.level.rawValue + 1
            panel.level = NSWindow.Level(rawValue: max(minLevel, aboveParent))
        }
        if !panel.isVisible || abs(panel.frame.origin.x - targetFrame.origin.x) > 1 || abs(panel.frame.origin.y - targetFrame.origin.y) > 1 || abs(panel.frame.size.height - targetFrame.size.height) > 1 {
            panel.setFrame(targetFrame, display: true)
        }
        if let parent = parentWindow, panel.parent != parent {
            parent.addChildWindow(panel, ordered: .above)
        }
        if !panel.isVisible {
            panel.orderFront(nil)
        }
    }

    public func hide() {
        guard panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}
