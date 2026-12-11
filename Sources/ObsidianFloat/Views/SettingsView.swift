import SwiftUI
import AppKit
import Carbon
import ObsidianFloatCore

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        TabView {
            vaultAndCaptureTab
                .tabItem {
                    Label("Vault 与写入", systemImage: "folder")
                }

            hotkeyAndEditorTab
                .tabItem {
                    Label("快捷键与外观", systemImage: "keyboard")
                }
        }
        .padding(16)
        .frame(width: 470, height: 390)
    }

    private var vaultAndCaptureTab: some View {
        Form {
            Section("Obsidian Vault") {
                if !appState.discoveredVaults.isEmpty {
                    Picker("已识别的 Vault", selection: Binding(
                        get: { settings.selectedVaultPath },
                        set: { appState.selectVault(path: $0) }
                    )) {
                        ForEach(appState.discoveredVaults) { vault in
                            Text("\(vault.name) (\(vault.path))").tag(vault.path)
                        }
                    }
                }

                HStack {
                    TextField("Vault 文件夹路径", text: Binding(
                        get: { settings.selectedVaultPath },
                        set: { appState.selectVault(path: $0) }
                    ))
                    .textFieldStyle(.roundedBorder)

                    Button("浏览…") {
                        pickVaultFolder()
                    }
                }

                HStack {
                    Button("刷新索引 (\(appState.indexedNotes.count) 篇笔记)") {
                        appState.reindexVault()
                    }
                    Spacer()
                    if let url = appState.currentVaultURL {
                        let cfg = appState.vaultService.loadDailyNoteConfig(vaultURL: url)
                        Text("日记规则: \(cfg.folder.isEmpty ? "根目录" : cfg.folder)/\(cfg.format)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("快速追加 (Quick Capture)") {
                TextField("收集箱路径 (相对 Vault)", text: $settings.inboxRelativePath)
                    .textFieldStyle(.roundedBorder)

                TextField("追加到指定标题下（留空则追加到文件末尾）", text: $settings.dailyNoteHeading)
                    .textFieldStyle(.roundedBorder)

                Toggle("快速追加时自动添加时间戳前缀", isOn: $settings.prependTimestampOnCapture)

                TextField("时间戳格式（如 HH:mm 或 YYYY-MM-DD HH:mm）", text: $settings.timestampFormat)
                    .textFieldStyle(.roundedBorder)
            }

            Section("图片附件") {
                TextField("附件目录（留空则自动读取 .obsidian/app.json，默认 Attachments）", text: $settings.attachmentFolderOverride)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .formStyle(.grouped)
    }

    private var hotkeyAndEditorTab: some View {
        Form {
            Section("全局快捷键") {
                HStack {
                    Text("呼出 / 收起浮窗")
                    Spacer()
                    HotkeyRecorderField(
                        keyCode: settings.hotkeyKeyCode,
                        modifiers: settings.hotkeyModifiers
                    ) { code, mods in
                        settings.updateHotkey(keyCode: code, modifiers: mods)
                    }
                    .frame(width: 170, height: 26)
                }

                if let err = appState.hotkeyStatusError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("已注册：\(GlobalHotkeyService.displayString(keyCode: settings.hotkeyKeyCode, modifiers: settings.hotkeyModifiers))（点击上方输入框可录制新组合键）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text("预设：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("⌥⇧Space") {
                        settings.updateHotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey))
                    }
                    .controlSize(.small)
                    Button("⌃⌥Space") {
                        settings.updateHotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
                    }
                    .controlSize(.small)
                    Button("⌥⇧N") {
                        settings.updateHotkey(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(optionKey | shiftKey))
                    }
                    .controlSize(.small)
                    Button("⌘/") {
                        settings.updateHotkey(keyCode: UInt32(kVK_ANSI_Slash), modifiers: UInt32(cmdKey))
                    }
                    .controlSize(.small)
                }

                Divider()

                HStack {
                    Text("收起 / 展开边缘条")
                    Spacer()
                    HotkeyRecorderField(
                        keyCode: settings.collapseHotkeyKeyCode,
                        modifiers: settings.collapseHotkeyModifiers
                    ) { code, mods in
                        settings.updateCollapseHotkey(keyCode: code, modifiers: mods)
                    }
                    .frame(width: 170, height: 26)
                }

                if let err = appState.collapseHotkeyStatusError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("已注册：\(GlobalHotkeyService.displayString(keyCode: settings.collapseHotkeyKeyCode, modifiers: settings.collapseHotkeyModifiers))（任何时候均可一键收起或展开）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text("预设：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("⌥⇧M") {
                        settings.updateCollapseHotkey(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(optionKey | shiftKey))
                    }
                    .controlSize(.small)
                    Button("⌃⌥M") {
                        settings.updateCollapseHotkey(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey))
                    }
                    .controlSize(.small)
                    Button("⌥⇧C") {
                        settings.updateCollapseHotkey(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(optionKey | shiftKey))
                    }
                    .controlSize(.small)
                }
            }

            Section("浮窗与编辑器") {
                Toggle("默认窗口置顶（可覆盖普通窗口与全屏应用）", isOn: $settings.isPinned)

                HStack {
                    Text("窗口透明度")
                    Slider(value: $settings.windowOpacity, in: 0.45...1.0, step: 0.02)
                    Text("\(Int(settings.windowOpacity * 100))%")
                        .monospacedDigit()
                        .frame(width: 42, alignment: .trailing)
                }

                HStack {
                    Text("字体大小")
                    Slider(value: $settings.fontSize, in: 11...22, step: 1)
                    Text("\(Int(settings.fontSize)) pt")
                        .monospacedDigit()
                        .frame(width: 42, alignment: .trailing)
                }
            }

            Section("内置快捷键说明") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("• ⌘↩：快速追加模式下写入笔记")
                    Text("• ⌘⇧M（或全局 ⌃⌥M）：收起 / 展开到屏幕边缘")
                    Text("• ⌘\\：放大 / 还原浮窗尺寸")
                    Text("• ⌘O / ⌘P：打开笔记快速切换器 / 新建笔记")
                    Text("• ⌘T：插入当前时间戳")
                    Text("• ⌘⇧L：切换当前行待办复选框 [ ] / [x]")
                    Text("• ⌘V / 拖拽：粘贴截图（含微信截图）或拖入图片/文件到附件目录")
                    Text("• [[ 与 #：分别触发双链笔记与标签自动补全")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func pickVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择 Obsidian Vault"
        if panel.runModal() == .OK, let url = panel.url {
            appState.selectVault(path: url.path)
        }
    }
}

struct HotkeyRecorderField: NSViewRepresentable {
    let keyCode: UInt32
    let modifiers: UInt32
    let onChange: (UInt32, UInt32) -> Void

    func makeNSView(context: Context) -> RecorderNSView {
        let view = RecorderNSView()
        view.onRecorded = onChange
        view.updateDisplay(keyCode: keyCode, modifiers: modifiers)
        return view
    }

    func updateNSView(_ nsView: RecorderNSView, context: Context) {
        nsView.onRecorded = onChange
        nsView.updateDisplay(keyCode: keyCode, modifiers: modifiers)
    }

    final class RecorderNSView: NSView {
        var onRecorded: ((UInt32, UInt32) -> Void)?
        private var isRecording = false
        private let label = NSTextField(labelWithString: "")

        override var acceptsFirstResponder: Bool { true }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.cornerRadius = 6
            layer?.borderWidth = 1

            label.alignment = .center
            label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
            refreshAppearance()
        }

        required init?(coder: NSCoder) { fatalError() }

        func updateDisplay(keyCode: UInt32, modifiers: UInt32) {
            if !isRecording {
                label.stringValue = GlobalHotkeyService.displayString(keyCode: keyCode, modifiers: modifiers)
                refreshAppearance()
            }
        }

        override func mouseDown(with event: NSEvent) {
            isRecording = true
            label.stringValue = "请按下组合键…"
            window?.makeFirstResponder(self)
            refreshAppearance()
        }

        override func resignFirstResponder() -> Bool {
            isRecording = false
            refreshAppearance()
            return super.resignFirstResponder()
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isRecording else { return super.performKeyEquivalent(with: event) }
            return captureKeyEvent(event)
        }

        override func keyDown(with event: NSEvent) {
            guard isRecording else {
                super.keyDown(with: event)
                return
            }
            _ = captureKeyEvent(event)
        }

        private func captureKeyEvent(_ event: NSEvent) -> Bool {
            if event.keyCode == UInt16(kVK_Escape) {
                isRecording = false
                window?.makeFirstResponder(nil)
                refreshAppearance()
                return true
            }
            let mods = GlobalHotkeyService.carbonModifiers(from: event.modifierFlags)
            guard mods != 0 else {
                NSSound.beep()
                return true
            }
            isRecording = false
            let code = UInt32(event.keyCode)
            label.stringValue = GlobalHotkeyService.displayString(keyCode: code, modifiers: mods)
            onRecorded?(code, mods)
            window?.makeFirstResponder(nil)
            refreshAppearance()
            return true
        }

        private func refreshAppearance() {
            if isRecording {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
                layer?.borderColor = NSColor.controlAccentColor.cgColor
            } else {
                layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
                layer?.borderColor = NSColor.separatorColor.cgColor
            }
        }
    }
}
