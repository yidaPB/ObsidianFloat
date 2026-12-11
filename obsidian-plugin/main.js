"use strict";
const { Plugin, PluginSettingTab, Setting, Notice } = require("obsidian");

const DEFAULT_SETTINGS = {
  inboxRelativePath: "Inbox.md",
  dailyNoteHeading: "",
  prependTimestampOnCapture: false,
  timestampFormat: "HH:mm",
  autoSyncOnStartup: true
};

class ObsidianFloatCompanionPlugin extends Plugin {
  async onload() {
    await this.loadSettings();

    this.addCommand({
      id: "toggle-float",
      name: "显示 / 隐藏 ObsidianFloat 浮窗",
      callback: () => this.openFloatURL("obsidianfloat://toggle")
    });

    this.addCommand({
      id: "open-active-note",
      name: "在 ObsidianFloat 中实时编辑当前笔记",
      checkCallback: (checking) => {
        const file = this.app.workspace.getActiveFile();
        if (!file || file.extension !== "md") return false;
        if (!checking) {
          const vaultPath = this.getVaultBasePath();
          const params = new URLSearchParams();
          if (vaultPath) params.set("vault", vaultPath);
          params.set("file", file.path);
          this.openFloatURL(`obsidianfloat://open?${params.toString()}`);
        }
        return true;
      }
    });

    this.addCommand({
      id: "quick-capture",
      name: "在 ObsidianFloat 中打开快速记录",
      callback: () => {
        const vaultPath = this.getVaultBasePath();
        const params = new URLSearchParams();
        if (vaultPath) params.set("vault", vaultPath);
        this.openFloatURL(`obsidianfloat://capture?${params.toString()}`);
      }
    });

    this.addCommand({
      id: "sync-config",
      name: "同步当前 Vault 与基础配置到 ObsidianFloat",
      callback: () => this.syncConfigToApp({ silent: false, notify: true })
    });

    this.addSettingTab(new ObsidianFloatSettingTab(this.app, this));

    this.app.workspace.onLayoutReady(() => {
      if (this.settings.autoSyncOnStartup) {
        this.syncConfigToApp({ silent: true, notify: false });
      }
    });
  }

  async loadSettings() {
    this.settings = Object.assign({}, DEFAULT_SETTINGS, await this.loadData());
  }

  async saveSettings() {
    await this.saveData(this.settings);
  }

  getVaultBasePath() {
    const adapter = this.app.vault.adapter;
    return adapter && typeof adapter.getBasePath === "function" ? adapter.getBasePath() : "";
  }

  async readObsidianAttachmentFolder() {
    try {
      const appJsonPath = `${this.app.vault.configDir}/app.json`;
      if (await this.app.vault.adapter.exists(appJsonPath)) {
        const raw = await this.app.vault.adapter.read(appJsonPath);
        const parsed = JSON.parse(raw);
        return typeof parsed.attachmentFolderPath === "string" ? parsed.attachmentFolderPath : "";
      }
    } catch (_) {}
    return "";
  }

  openFloatURL(urlString) {
    window.open(urlString);
  }

  async syncConfigToApp({ silent = false, notify = true } = {}) {
    const vaultPath = this.getVaultBasePath();
    if (!vaultPath) {
      if (notify) new Notice("未检测到本地 Vault 路径");
      return;
    }

    const params = new URLSearchParams();
    params.set("vault", vaultPath);
    if (this.settings.inboxRelativePath.trim()) {
      params.set("inbox", this.settings.inboxRelativePath.trim());
    }
    params.set("heading", this.settings.dailyNoteHeading || "");
    const attachmentFolder = await this.readObsidianAttachmentFolder();
    if (attachmentFolder) {
      params.set("attachmentFolder", attachmentFolder);
    }
    params.set("prependTimestamp", this.settings.prependTimestampOnCapture ? "1" : "0");
    if (this.settings.timestampFormat.trim()) {
      params.set("timestampFormat", this.settings.timestampFormat.trim());
    }
    if (silent) params.set("silent", "1");

    this.openFloatURL(`obsidianfloat://sync-config?${params.toString()}`);
    if (notify) new Notice("已将 Vault 与基础配置同步到 ObsidianFloat");
  }
}

class ObsidianFloatSettingTab extends PluginSettingTab {
  constructor(app, plugin) {
    super(app, plugin);
    this.plugin = plugin;
  }

  display() {
    const { containerEl } = this;
    containerEl.empty();
    containerEl.createEl("h2", { text: "ObsidianFloat Companion" });

    const statusCard = containerEl.createDiv({ cls: "obsidian-float-status-card" });
    statusCard.createDiv({
      text: `当前 Vault：${this.plugin.getVaultBasePath() || "未知"}`
    });

    new Setting(containerEl)
      .setName("立即同步配置到浮窗")
      .setDesc("将当前 Vault 路径、附件目录与 Quick Capture 设置通过 obsidianfloat://sync-config 写入 ObsidianFloat")
      .addButton((btn) =>
        btn
          .setButtonText("同步配置")
          .setCta()
          .onClick(() => this.plugin.syncConfigToApp({ silent: false, notify: true }))
      );

    new Setting(containerEl)
      .setName("呼出 / 隐藏 ObsidianFloat 浮窗")
      .setDesc("通过 obsidianfloat://toggle 切换浮窗显示状态")
      .addButton((btn) =>
        btn.setButtonText("切换浮窗").onClick(() => this.plugin.openFloatURL("obsidianfloat://toggle"))
      );

    new Setting(containerEl)
      .setName("收集箱文件相对路径")
      .addText((text) =>
        text
          .setPlaceholder("Inbox.md")
          .setValue(this.plugin.settings.inboxRelativePath)
          .onChange(async (value) => {
            this.plugin.settings.inboxRelativePath = value;
            await this.plugin.saveSettings();
          })
      );

    new Setting(containerEl)
      .setName("追加到指定标题下（可选）")
      .addText((text) =>
        text
          .setPlaceholder("## 随手记")
          .setValue(this.plugin.settings.dailyNoteHeading)
          .onChange(async (value) => {
            this.plugin.settings.dailyNoteHeading = value;
            await this.plugin.saveSettings();
          })
      );

    new Setting(containerEl)
      .setName("快速记录自动加时间戳")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.prependTimestampOnCapture).onChange(async (value) => {
          this.plugin.settings.prependTimestampOnCapture = value;
          await this.plugin.saveSettings();
        })
      );

    new Setting(containerEl)
      .setName("时间戳格式")
      .addText((text) =>
        text
          .setPlaceholder("HH:mm")
          .setValue(this.plugin.settings.timestampFormat)
          .onChange(async (value) => {
            this.plugin.settings.timestampFormat = value;
            await this.plugin.saveSettings();
          })
      );

    new Setting(containerEl)
      .setName("启动 Obsidian 时自动同步配置")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.autoSyncOnStartup).onChange(async (value) => {
          this.plugin.settings.autoSyncOnStartup = value;
          await this.plugin.saveSettings();
        })
      );
  }
}

module.exports = ObsidianFloatCompanionPlugin;
