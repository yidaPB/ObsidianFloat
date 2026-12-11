import SwiftUI
import AppKit
import ObsidianFloatCore

struct VaultOnboardingOverlay: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("确认 Obsidian Vault 路径")
                            .font(.system(size: 14, weight: .semibold))
                        Text("首次启动请确认你的笔记仓库目录，以确保正常读写与检索笔记")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Divider().opacity(0.35)

                if !appState.discoveredVaults.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("检测到本地 Obsidian 仓库：")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)

                        ScrollView {
                            VStack(spacing: 5) {
                                ForEach(appState.discoveredVaults) { vault in
                                    let selected = settings.selectedVaultPath == vault.path
                                    Button {
                                        appState.previewVaultForOnboarding(path: vault.path)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                                .font(.system(size: 13))
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(vault.name)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .foregroundStyle(.primary)
                                                Text(vault.path)
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(selected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: 120)
                    }
                } else {
                    Text("未自动检测到 Obsidian 仓库，请点击下方按钮手动选择你的 Vault 文件夹。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("当前路径：")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField("选择或输入 Vault 路径", text: Binding(
                            get: { settings.selectedVaultPath },
                            set: { appState.previewVaultForOnboarding(path: $0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))

                        Button("浏览…") {
                            pickVaultFolder()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        if appState.isIndexing {
                            ProgressView()
                                .controlSize(.mini)
                            Text("正在扫描仓库笔记…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let err = appState.indexErrorMessage {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                        } else if appState.currentVaultURL != nil {
                            Image(systemName: "doc.text.magnifyingglass")
                                .foregroundStyle(.green)
                                .font(.caption)
                            Text("已识别到 \(appState.indexedNotes.count) 篇 Markdown 笔记")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Divider().opacity(0.35)

                HStack {
                    Button("重新扫描本地 Vault") {
                        appState.discoveredVaults = appState.vaultService.discoverVaults()
                        appState.reindexVault()
                    }
                    .controlSize(.small)

                    Spacer()

                    Button("确认并使用此 Vault") {
                        appState.confirmVaultSelection(path: settings.selectedVaultPath)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(appState.currentVaultURL == nil)
                }
            }
            .padding(16)
            .frame(maxWidth: 380)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.28), radius: 20, y: 8)
            .padding(16)
        }
    }

    private func pickVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择此 Obsidian Vault"
        if panel.runModal() == .OK, let url = panel.url {
            appState.previewVaultForOnboarding(path: url.path)
        }
    }
}
