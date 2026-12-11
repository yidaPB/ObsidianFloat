import SwiftUI
import AppKit
import ObsidianFloatCore

struct FloatingRootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: AppSettings
    @State private var showOpacityPopover = false

    var body: some View {
        Group {
            if appState.isCollapsed {
                collapsedPillView
            } else {
                expandedView
            }
        }
        .background(VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow))
        .clipShape(pillOrPanelShape)
        .overlay(
            pillOrPanelShape
                .strokeBorder(Color.primary.opacity(appState.isCollapsed ? 0.2 : 0.16), lineWidth: 0.85)
        )
    }

    private var pillOrPanelShape: UnevenRoundedRectangle {
        let r: CGFloat = appState.isCollapsed ? 18 : 12
        return UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r, bottomTrailingRadius: r, topTrailingRadius: r, style: .continuous)
    }

    // MARK: - Collapsed Edge Pill

    private var collapsedPillView: some View {
        HStack(spacing: 6) {
            ZStack {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)

                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)

                    Text(collapsedLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())

                WindowDragHandle(onDoubleClick: {
                    appState.onToggleCollapseRequested?()
                })
            }

            Button {
                appState.onToggleCollapseRequested?()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("展开浮窗 (也可双击胶囊条)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var collapsedLabel: String {
        switch settings.editorMode {
        case .quickCapture:
            return settings.captureTarget == .dailyNote ? "速记 · \(appState.dailyNotePreviewName())" : "速记 · 收集箱"
        case .liveNote:
            return appState.activeLiveNote?.title ?? "实时笔记"
        }
    }

    // MARK: - Expanded Window

    private var expandedView: some View {
        ZStack {
            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.35)

                if let conflict = appState.liveNoteConflictMessage, settings.editorMode == .liveNote {
                    conflictBanner(conflict)
                    Divider().opacity(0.3)
                }

                editorArea

                Divider().opacity(0.35)
                bottomBar
            }

            if let toast = appState.toastMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: appState.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(appState.toastIsError ? Color.orange : Color.green)
                        Text(toast)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .padding(.bottom, 48)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(.easeOut(duration: 0.18), value: appState.toastMessage)
                .allowsHitTesting(false)
            }

            if appState.showQuickSwitcher {
                QuickSwitcherOverlay()
                    .environmentObject(appState)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        ZStack {
            WindowDragHandle()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                // Mode segmented pill
                HStack(spacing: 2) {
                    ForEach(EditorMode.allCases) { mode in
                        Button {
                            appState.switchMode(to: mode)
                        } label: {
                            Text(mode.label)
                                .font(.system(size: 11.5, weight: settings.editorMode == mode ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(settings.editorMode == mode ? Color.accentColor.opacity(0.22) : Color.clear)
                                )
                                .foregroundStyle(settings.editorMode == mode ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                // Current note / vault pill
                HStack(spacing: 4) {
                    if settings.editorMode == .liveNote {
                        Button {
                            appState.showQuickSwitcher = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 10.5))
                                Text(appState.activeLiveNote?.title ?? "选择笔记")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .help("切换/新建笔记 (⌘O)")

                        WindowDragHandle()
                            .frame(maxWidth: .infinity, maxHeight: 24)
                    } else {
                        ZStack(alignment: .leading) {
                            HStack(spacing: 4) {
                                Text(appState.currentVaultName)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                            }
                            WindowDragHandle()
                                .frame(maxWidth: .infinity, maxHeight: 24)
                        }
                    }
                }

                // Right window controls
                HStack(spacing: 3) {
                    Button {
                        showOpacityPopover.toggle()
                    } label: {
                        Image(systemName: "circle.lefthalf.filled")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 24)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("调节透明度")
                    .popover(isPresented: $showOpacityPopover, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("窗口透明度")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Text("\(Int(settings.windowOpacity * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $settings.windowOpacity, in: 0.45...1.0, step: 0.02)
                                .frame(width: 170)
                        }
                        .padding(12)
                    }

                    Button {
                        settings.isPinned.toggle()
                    } label: {
                        Image(systemName: settings.isPinned ? "pin.fill" : "pin.slash")
                            .font(.system(size: 11.5))
                            .frame(width: 24, height: 24)
                            .foregroundStyle(settings.isPinned ? Color.accentColor : Color.secondary)
                            .background(
                                settings.isPinned ? Color.accentColor.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(settings.isPinned ? "已置顶（点击取消置顶）" : "点击置顶浮窗")

                    Button {
                        appState.onToggleZoomRequested?()
                    } label: {
                        Image(systemName: appState.isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5))
                            .frame(width: 24, height: 24)
                            .foregroundStyle(appState.isZoomed ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(appState.isZoomed ? "还原浮窗大小 (⌘\\)" : "放大浮窗 (⌘\\)")

                    Button {
                        appState.onToggleCollapseRequested?()
                    } label: {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 24)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("收起 / 展开边缘条 (⌘⇧M，全局 ⌃⌥M)")

                    Button {
                        appState.onOpenSettingsRequested?()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 24)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("设置 (⌘,)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .frame(height: 38)
    }

    // MARK: - Conflict Banner

    private func conflictBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text(message)
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button("合并保留双方") {
                appState.resolveConflictKeepingBoth()
            }
            .font(.caption)
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button("加载磁盘版") {
                appState.reloadActiveLiveNoteFromDisk()
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button("覆盖保存") {
                appState.flushLiveNoteSync(force: true)
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.orange.opacity(0.12))
    }

    // MARK: - Editor Area

    private var editorArea: some View {
        let textBinding = Binding<String>(
            get: {
                settings.editorMode == .quickCapture ? appState.quickCaptureText : appState.liveNoteContent
            },
            set: { newVal in
                if settings.editorMode == .quickCapture {
                    appState.quickCaptureText = newVal
                } else {
                    appState.updateLiveNoteContent(newVal)
                }
            }
        )

        let placeholder = settings.editorMode == .quickCapture
            ? "边看边记… 输入 [[ 关联双链，# 标签，⌘V 粘贴截图，⌘↩ 追加到笔记"
            : "开始编辑 Markdown… ⌘O 切换/新建笔记，[[ 双链，# 标签，⌘V 粘贴截图"

        return MarkdownTextView(
            text: textBinding,
            documentKey: appState.currentEditorTextBindingKey,
            fontSize: settings.fontSize,
            placeholder: placeholder,
            onSubmitShortcut: {
                if settings.editorMode == .quickCapture {
                    appState.submitQuickCapture()
                }
            },
            onOpenQuickSwitcher: {
                appState.showQuickSwitcher = true
            },
            onSaveAttachment: { data, originalName, ext in
                appState.saveAttachmentToVault(data, originalFilename: originalName, fileExtension: ext)
            },
            autocompleteProvider: { kind, query in
                switch kind {
                case .wikilink:
                    return appState.searchNotes(query: query, limit: 18).map { note in
                        AutocompleteMatch(
                            id: "note-\(note.id)",
                            title: note.title,
                            subtitle: note.folderPath,
                            insertText: "[[\(note.wikilinkTarget)]]",
                            kind: .wikilink
                        )
                    }
                case .tag:
                    return appState.searchTags(query: query, limit: 18).map { tag in
                        AutocompleteMatch(
                            id: "tag-\(tag)",
                            title: "#\(tag)",
                            subtitle: nil,
                            insertText: "#\(tag)",
                            kind: .tag
                        )
                    }
                }
            },
            timestampProvider: {
                appState.formattedTimestampNow()
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 8) {
            if settings.editorMode == .quickCapture {
                Menu {
                    Picker("写入目标", selection: $settings.captureTarget) {
                        ForEach(CaptureTarget.allCases) { t in
                            Text(t == .dailyNote ? "今日日记 (\(appState.dailyNotePreviewName()))" : "收集箱 (\(settings.inboxRelativePath))")
                                .tag(t)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: settings.captureTarget == .dailyNote ? "calendar" : "tray")
                            .font(.system(size: 11))
                        Text(settings.captureTarget == .dailyNote ? appState.dailyNotePreviewName() : settings.inboxRelativePath)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("选择追加写入目标")

                Button {
                    NotificationCenter.default.post(name: .insertTimestampInEditor, object: nil)
                } label: {
                    Image(systemName: "clock")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("插入时间戳 (⌘T)")

                Button {
                    appState.openCurrentInObsidian()
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("在 Obsidian 中打开目标笔记")

                Spacer()

                Button {
                    appState.submitQuickCapture()
                } label: {
                    HStack(spacing: 4) {
                        Text("写入")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("⌘↩")
                            .font(.system(size: 10))
                            .opacity(0.8)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(appState.quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(appState.quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            } else {
                Button {
                    appState.openDailyNoteInLiveMode()
                } label: {
                    Label("今日日记", systemImage: "calendar")
                        .font(.system(size: 11))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("快速切到今日日记")

                Button {
                    NotificationCenter.default.post(name: .insertTimestampInEditor, object: nil)
                } label: {
                    Image(systemName: "clock")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("插入时间戳 (⌘T)")

                Button {
                    appState.openCurrentInObsidian()
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("在 Obsidian 中打开此笔记")

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(appState.liveNoteDirty ? Color.orange : Color.green)
                        .frame(width: 6, height: 6)
                    Text(appState.liveNoteDirty ? "保存中…" : "已同步")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}

// MARK: - AppKit Bridges

struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct WindowDragHandle: NSViewRepresentable {
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> DraggableNSView {
        let view = DraggableNSView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DraggableNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }

    final class DraggableNSView: NSView {
        var onDoubleClick: (() -> Void)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, let onDoubleClick {
                onDoubleClick()
                return
            }
            window?.performDrag(with: event)
        }
    }
}
