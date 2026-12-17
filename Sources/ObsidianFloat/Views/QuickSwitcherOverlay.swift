import SwiftUI
import AppKit
import ObsidianFloatCore

struct QuickSwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0

    private var results: [NoteItem] {
        appState.searchNotes(query: query, limit: 25)
    }

    private var canCreateNewNote: Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !results.contains { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture {
                    appState.showQuickSwitcher = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)

                    QuickSwitcherSearchField(
                        text: $query,
                        placeholder: "搜索 Vault 笔记或输入名称新建…",
                        onMoveUp: {
                            if !results.isEmpty {
                                selectedIndex = (selectedIndex - 1 + results.count) % results.count
                            }
                        },
                        onMoveDown: {
                            if !results.isEmpty {
                                selectedIndex = (selectedIndex + 1) % results.count
                            }
                        },
                        onSubmit: {
                            confirmSelection()
                        },
                        onCancel: {
                            appState.showQuickSwitcher = false
                        }
                    )
                    .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 22)

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        appState.showQuickSwitcher = false
                    } label: {
                        Text("Esc")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().opacity(0.4)

                // Quick shortcuts row
                HStack(spacing: 6) {
                    Button {
                        appState.showQuickSwitcher = false
                        appState.openDailyNoteInLiveMode()
                    } label: {
                        Label("今日日记", systemImage: "calendar")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        appState.showQuickSwitcher = false
                        appState.openInboxInLiveMode()
                    } label: {
                        Label("收集箱", systemImage: "tray")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if appState.isIndexing {
                        ProgressView()
                            .controlSize(.mini)
                    }

                    Text("\(appState.currentVaultName) · \(appState.indexedNotes.count) 篇")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    Button {
                        appState.reindexVault()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("重新扫描 Vault 笔记")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

                Divider().opacity(0.3)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if canCreateNewNote {
                                Button {
                                    let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
                                    appState.createAndOpenNote(title: title)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                        Text("新建笔记：\(query.trimmingCharacters(in: .whitespacesAndNewlines))")
                                            .font(.system(size: 13, weight: .medium))
                                        Spacer()
                                        Text("新建")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                            if results.isEmpty && !appState.isIndexing {
                                VStack(spacing: 8) {
                                    if let err = appState.indexErrorMessage {
                                        Text(err)
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                            .multilineTextAlignment(.center)
                                    } else if appState.indexedNotes.isEmpty {
                                        Text("当前 Vault（\(appState.currentVaultName)）未扫描到笔记")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("没有匹配的笔记")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    if appState.indexedNotes.isEmpty {
                                        Button("切换或重新授权 Vault 路径") {
                                            appState.showQuickSwitcher = false
                                            appState.showVaultOnboarding = true
                                        }
                                        .font(.caption)
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 20)
                                .padding(.horizontal, 12)
                            }

                            ForEach(Array(results.enumerated()), id: \.element.id) { idx, note in
                                Button {
                                    appState.openLiveNote(note)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.text")
                                            .font(.caption)
                                            .foregroundStyle(idx == selectedIndex ? Color.white : Color.secondary)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(note.title)
                                                .font(.system(size: 13, weight: .medium))
                                                .lineLimit(1)
                                            if !note.folderPath.isEmpty {
                                                Text(note.folderPath)
                                                    .font(.system(size: 10.5))
                                                    .opacity(0.7)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(idx == selectedIndex ? Color.accentColor : Color.clear)
                                    )
                                    .foregroundStyle(idx == selectedIndex ? Color.white : Color.primary)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(note.id)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: selectedIndex) { _, newIdx in
                        if results.indices.contains(newIdx) {
                            proxy.scrollTo(results[newIdx].id, anchor: .center)
                        }
                    }
                    .onChange(of: query) { _, _ in
                        if let first = results.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
                .frame(height: 260)
            }
            .frame(maxWidth: 370)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            .padding(18)
        }
        .onAppear {
            selectedIndex = 0
            appState.onMakePanelKeyRequested?()
            if !appState.isIndexing {
                appState.reindexVault(includeTags: false)
            }
        }
        .onDisappear {
            NotificationCenter.default.post(name: .focusObsidianFloatEditor, object: nil)
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
    }

    private func confirmSelection() {
        if !results.isEmpty && selectedIndex < results.count {
            appState.openLiveNote(results[selectedIndex])
        } else if canCreateNewNote {
            let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
            appState.createAndOpenNote(title: title)
        }
    }
}

// MARK: - AppKit NSTextField Bridge for Non-Activating NSPanel

/// SwiftUI's TextField + @FocusState refuses focus inside a `.nonactivatingPanel` when `NSApp.isActive == false`
/// (e.g. while floating over Safari/Chrome). Wrapping AppKit's `NSTextField` allows `window.makeFirstResponder`
/// and `↑`/`↓`/`Return`/`Esc`/`⌘V` to work reliably without activating the app or leaving full-screen Spaces.
private struct QuickSwitcherSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> PanelSearchNSTextField {
        let tf = PanelSearchNSTextField()
        tf.delegate = context.coordinator
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.font = NSFont.systemFont(ofSize: 13.5)
        tf.textColor = .labelColor
        tf.placeholderString = placeholder
        tf.cell?.usesSingleLineMode = true
        tf.cell?.wraps = false
        tf.cell?.isScrollable = true
        tf.stringValue = text
        return tf
    }

    func updateNSView(_ nsView: PanelSearchNSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickSwitcherSearchField

        init(_ parent: QuickSwitcherSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            if parent.text != tf.stringValue {
                parent.text = tf.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}

final class PanelSearchNSTextField: NSTextField {
    private var didAutoFocus = false

    override var needsPanelToBecomeKey: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            didAutoFocus = false
            return
        }
        guard !didAutoFocus else { return }
        didAutoFocus = true
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            (window as? FloatingPanel)?.prepareToAcquireKey()
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let panel = window as? FloatingPanel, !panel.isKeyWindow {
            panel.prepareToAcquireKey()
        }
        window?.makeKeyAndOrderFront(nil)
        super.mouseDown(with: event)
    }
}
