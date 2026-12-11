"use strict";

const { Plugin, PluginSettingTab, Setting, Notice, Modal, TFile, moment, normalizePath } = require("obsidian");

const DEFAULT_SETTINGS = {
  defaultTarget: "daily",
  inboxPath: "Inbox.md",
  dailyNoteHeading: "",
  prependTimestamp: true,
  timestampFormat: "HH:mm",
  alwaysOnTop: true,
  visibleOnAllWorkspaces: true,
  opacity: 1.0,
  windowWidth: 440,
  windowHeight: 560,
  zoomWidth: 760,
  zoomHeight: 780
};

class QuickCaptureModal extends Modal {
  constructor(app, plugin) {
    super(app);
    this.plugin = plugin;
    this.target = plugin.settings.defaultTarget === "inbox" ? "inbox" : "daily";
    this.text = "";
  }

  onOpen() {
    const { contentEl } = this;
    contentEl.empty();
    contentEl.createEl("h3", { text: "ObsidianFloat 快速记录" });

    const targetRow = contentEl.createDiv({ cls: "obsidian-float-bar-group" });
    const dailyBtn = targetRow.createEl("button", {
      text: "今日日记",
      cls: `obsidian-float-btn ${this.target === "daily" ? "is-active" : ""}`
    });
    const inboxBtn = targetRow.createEl("button", {
      text: `收集箱 (${this.plugin.settings.inboxPath || "Inbox.md"})`,
      cls: `obsidian-float-btn ${this.target === "inbox" ? "is-active" : ""}`
    });

    const updateBtns = () => {
      dailyBtn.toggleClass("is-active", this.target === "daily");
      inboxBtn.toggleClass("is-active", this.target === "inbox");
    };
    dailyBtn.onclick = () => { this.target = "daily"; updateBtns(); };
    inboxBtn.onclick = () => { this.target = "inbox"; updateBtns(); };

    const textarea = contentEl.createEl("textarea", {
      cls: "obsidian-float-capture-textarea",
      attr: { placeholder: "输入灵感或待办，⌘+Enter 快速写入…" }
    });
    textarea.addEventListener("input", () => { this.text = textarea.value; });
    textarea.addEventListener("keydown", (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
        e.preventDefault();
        this.submit();
      }
    });

    const footer = contentEl.createDiv({ cls: "obsidian-float-capture-footer" });
    footer.createSpan({ text: "快捷键：⌘↩ 提交 · Esc 取消", cls: "setting-item-description" });
    const submitBtn = footer.createEl("button", { text: "写入笔记", cls: "mod-cta" });
    submitBtn.onclick = () => this.submit();

    setTimeout(() => textarea.focus(), 30);
  }

  async submit() {
    const content = this.text.trim();
    if (!content) {
      this.close();
      return;
    }
    try {
      await this.plugin.appendQuickCapture(content, this.target);
      new Notice(this.target === "daily" ? "已追加到今日日记" : "已追加到收集箱");
      this.close();
    } catch (err) {
      new Notice(`写入失败：${err.message}`);
    }
  }
}

class ObsidianFloatPurePlugin extends Plugin {
  async onload() {
    await this.loadSettings();

    this.popoutLeaf = null;
    this.popoutWin = null;
    this.nativeWin = null;
    this.isCollapsed = false;
    this.isZoomed = false;
    this.savedBoundsBeforeCollapse = null;
    this.savedBoundsBeforeZoom = null;

    this.addRibbonIcon("pin", "显示 / 隐藏 ObsidianFloat 悬浮窗", () => {
      this.toggleFloatWindow();
    });

    this.addCommand({
      id: "toggle-window",
      name: "显示 / 隐藏悬浮窗",
      callback: () => this.toggleFloatWindow()
    });

    this.addCommand({
      id: "open-active-in-float",
      name: "在悬浮窗中打开当前笔记",
      checkCallback: (checking) => {
        const file = this.app.workspace.getActiveFile();
        if (!file || !(file instanceof TFile)) return false;
        if (!checking) this.openFileInFloat(file);
        return true;
      }
    });

    this.addCommand({
      id: "open-daily-in-float",
      name: "在悬浮窗中打开今日日记",
      callback: () => this.openDailyNoteInFloat()
    });

    this.addCommand({
      id: "open-inbox-in-float",
      name: "在悬浮窗中打开收集箱",
      callback: () => this.openInboxInFloat()
    });

    this.addCommand({
      id: "quick-capture",
      name: "快速记录（追加到日记或收集箱）",
      callback: () => new QuickCaptureModal(this.app, this).open()
    });

    this.addCommand({
      id: "toggle-collapse",
      name: "折叠 / 展开悬浮窗边缘条",
      callback: () => this.toggleCollapse()
    });

    this.addCommand({
      id: "toggle-zoom",
      name: "放大 / 还原悬浮窗尺寸",
      callback: () => this.toggleZoom()
    });

    this.registerObsidianProtocolHandler("float-note", async (params) => {
      const action = (params.action || "toggle").toLowerCase();
      if (action === "toggle") await this.toggleFloatWindow();
      else if (action === "daily") await this.openDailyNoteInFloat();
      else if (action === "inbox") await this.openInboxInFloat();
      else if (action === "collapse") this.toggleCollapse();
      else if (action === "zoom") this.toggleZoom();
      else if (action === "capture") new QuickCaptureModal(this.app, this).open();
    });

    this.addSettingTab(new ObsidianFloatPureSettingTab(this.app, this));
  }

  onunload() {
    if (this.nativeWin && !this.nativeWin.isDestroyed()) {
      try {
        this.nativeWin.setAlwaysOnTop(false);
        this.nativeWin.setOpacity(1);
      } catch (_) {}
    }
  }

  async loadSettings() {
    this.settings = Object.assign({}, DEFAULT_SETTINGS, await this.loadData());
  }

  async saveSettings() {
    await this.saveData(this.settings);
    this.applyWindowOptions();
  }

  isFloatAlive() {
    return !!(
      this.popoutWin &&
      !this.popoutWin.closed &&
      this.nativeWin &&
      !this.nativeWin.isDestroyed()
    );
  }

  async ensureFloatWindow(initialFile = null) {
    if (this.isFloatAlive()) {
      if (initialFile && this.popoutLeaf) {
        await this.popoutLeaf.openFile(initialFile);
      }
      return;
    }

    const leaf = this.app.workspace.openPopoutLeaf({
      size: {
        width: this.settings.windowWidth,
        height: this.settings.windowHeight
      }
    });
    this.popoutLeaf = leaf;

    const targetFile = initialFile || (await this.resolveDefaultFile());
    if (targetFile) {
      await leaf.openFile(targetFile);
    }

    await new Promise((r) => setTimeout(r, 120));

    const win = leaf.view?.containerEl?.win || leaf.getContainer?.()?.win || activeWindow;
    this.popoutWin = win;
    this.nativeWin = win?.electronWindow || null;

    this.isCollapsed = false;
    this.isZoomed = false;
    this.savedBoundsBeforeCollapse = null;
    this.savedBoundsBeforeZoom = null;

    if (this.popoutWin) {
      this.decoratePopoutWindow(this.popoutWin);
      this.bindPopoutShortcuts(this.popoutWin);
      this.popoutWin.addEventListener("beforeunload", () => {
        this.popoutLeaf = null;
        this.popoutWin = null;
        this.nativeWin = null;
        this.isCollapsed = false;
        this.isZoomed = false;
      });
    }

    this.applyWindowOptions();
  }

  bindPopoutShortcuts(win) {
    win.addEventListener("keydown", (e) => {
      const mod = e.metaKey || e.ctrlKey;
      if (mod && !e.shiftKey && !e.altKey && e.key === "\\") {
        e.preventDefault();
        this.toggleZoom();
      } else if (mod && e.shiftKey && !e.altKey && e.key.toLowerCase() === "m") {
        e.preventDefault();
        this.toggleCollapse();
      }
    });
  }

  decoratePopoutWindow(win) {
    const doc = win.document;
    doc.body.classList.add("obsidian-float-popout");
    if (/Mac/i.test(win.navigator?.platform || win.navigator?.userAgent || "")) {
      doc.body.classList.add("is-macos");
    }

    doc.querySelector(".obsidian-float-bar")?.remove();
    doc.querySelector(".obsidian-float-pill")?.remove();

    const bar = doc.createElement("div");
    bar.className = "obsidian-float-bar";

    const leftGroup = doc.createElement("div");
    leftGroup.className = "obsidian-float-bar-group";

    const makeBtn = (label, title, onClick) => {
      const btn = doc.createElement("button");
      btn.className = "obsidian-float-btn";
      btn.textContent = label;
      btn.title = title;
      btn.addEventListener("click", (e) => {
        e.stopPropagation();
        onClick(btn);
      });
      return btn;
    };

    leftGroup.appendChild(makeBtn("今日日记", "打开今日日记", () => this.openDailyNoteInFloat()));
    leftGroup.appendChild(makeBtn("收集箱", "打开收集箱", () => this.openInboxInFloat()));
    leftGroup.appendChild(makeBtn("+ 速记", "快速追加", () => new QuickCaptureModal(this.app, this).open()));

    const rightGroup = doc.createElement("div");
    rightGroup.className = "obsidian-float-bar-group";

    const pinBtn = makeBtn(this.settings.alwaysOnTop ? "📌 置顶" : "置顶", "切换窗口置顶", async (btn) => {
      this.settings.alwaysOnTop = !this.settings.alwaysOnTop;
      await this.saveSettings();
      btn.textContent = this.settings.alwaysOnTop ? "📌 置顶" : "置顶";
      btn.classList.toggle("is-active", this.settings.alwaysOnTop);
    });
    pinBtn.classList.toggle("is-active", this.settings.alwaysOnTop);

    const zoomBtn = makeBtn("⤢", "放大 / 还原窗口 (⌘\\)", () => this.toggleZoom());
    const collapseBtn = makeBtn("▸|", "折叠到屏幕边缘 (⌘⇧M)", () => this.toggleCollapse());
    const hideBtn = makeBtn("—", "隐藏悬浮窗", () => this.hideFloatWindow());

    rightGroup.appendChild(pinBtn);
    rightGroup.appendChild(zoomBtn);
    rightGroup.appendChild(collapseBtn);
    rightGroup.appendChild(hideBtn);

    bar.appendChild(leftGroup);
    bar.appendChild(rightGroup);

    const pill = doc.createElement("div");
    pill.className = "obsidian-float-pill";
    pill.textContent = "FLOAT";
    pill.title = "点击展开悬浮窗";
    pill.addEventListener("click", () => this.toggleCollapse());

    doc.body.insertBefore(bar, doc.body.firstChild);
    doc.body.appendChild(pill);
  }

  applyWindowOptions() {
    if (!this.isFloatAlive()) return;
    const bw = this.nativeWin;
    try {
      if (this.settings.alwaysOnTop) {
        bw.setAlwaysOnTop(true, "screen-saver");
      } else {
        bw.setAlwaysOnTop(false);
      }
      if (typeof bw.setVisibleOnAllWorkspaces === "function") {
        bw.setVisibleOnAllWorkspaces(this.settings.visibleOnAllWorkspaces, {
          visibleOnFullScreen: this.settings.visibleOnAllWorkspaces
        });
      }
      if (typeof bw.setOpacity === "function") {
        bw.setOpacity(Math.min(1, Math.max(0.5, this.settings.opacity)));
      }
    } catch (err) {
      console.warn("[ObsidianFloat] applyWindowOptions failed:", err);
    }
  }

  async toggleFloatWindow() {
    if (!this.isFloatAlive()) {
      await this.ensureFloatWindow();
      return;
    }
    const bw = this.nativeWin;
    if (this.isCollapsed) {
      this.toggleCollapse();
      bw.show();
      bw.focus();
      return;
    }
    if (bw.isVisible()) {
      this.hideFloatWindow();
    } else {
      this.showFloatWindow();
    }
  }

  showFloatWindow() {
    if (!this.isFloatAlive()) return;
    const bw = this.nativeWin;
    this.applyWindowOptions();
    bw.show();
    bw.focus();
  }

  hideFloatWindow() {
    if (!this.isFloatAlive()) return;
    this.nativeWin.hide();
  }

  toggleCollapse() {
    if (!this.isFloatAlive()) {
      this.ensureFloatWindow();
      return;
    }
    const bw = this.nativeWin;
    const doc = this.popoutWin.document;

    if (!this.isCollapsed) {
      this.savedBoundsBeforeCollapse = bw.getBounds();
      const screenWidth = this.popoutWin.screen.availWidth || 1440;
      const pillWidth = 32;
      const pillHeight = 140;
      const b = this.savedBoundsBeforeCollapse;
      const snapLeft = b.x + b.width / 2 < screenWidth / 2;
      const newX = snapLeft ? 0 : Math.max(0, screenWidth - pillWidth);
      const newY = Math.max(40, b.y + Math.floor((b.height - pillHeight) / 2));

      doc.body.classList.add("obsidian-float-collapsed");
      bw.setMinimumSize(pillWidth, pillHeight);
      bw.setBounds({ x: newX, y: newY, width: pillWidth, height: pillHeight }, true);
      this.isCollapsed = true;
    } else {
      doc.body.classList.remove("obsidian-float-collapsed");
      bw.setMinimumSize(300, 220);
      if (this.savedBoundsBeforeCollapse) {
        bw.setBounds(this.savedBoundsBeforeCollapse, true);
      }
      this.isCollapsed = false;
      bw.focus();
    }
  }

  toggleZoom() {
    if (!this.isFloatAlive()) return;
    if (this.isCollapsed) this.toggleCollapse();

    const bw = this.nativeWin;
    if (!this.isZoomed) {
      this.savedBoundsBeforeZoom = bw.getBounds();
      const b = this.savedBoundsBeforeZoom;
      const targetW = this.settings.zoomWidth;
      const targetH = this.settings.zoomHeight;
      const screenW = this.popoutWin.screen.availWidth || 1440;
      const screenH = this.popoutWin.screen.availHeight || 900;
      const newX = Math.max(0, Math.min(b.x, screenW - targetW));
      const newY = Math.max(24, Math.min(b.y, screenH - targetH));
      bw.setBounds({ x: newX, y: newY, width: targetW, height: targetH }, true);
      this.isZoomed = true;
    } else {
      if (this.savedBoundsBeforeZoom) {
        bw.setBounds(this.savedBoundsBeforeZoom, true);
      }
      this.isZoomed = false;
    }
  }

  async openFileInFloat(file) {
    await this.ensureFloatWindow(file);
    this.showFloatWindow();
  }

  async openDailyNoteInFloat() {
    const file = await this.getOrCreateDailyNote();
    await this.openFileInFloat(file);
  }

  async openInboxInFloat() {
    const file = await this.getOrCreateInboxNote();
    await this.openFileInFloat(file);
  }

  async resolveDefaultFile() {
    if (this.settings.defaultTarget === "active") {
      const active = this.app.workspace.getActiveFile();
      if (active instanceof TFile) return active;
    }
    if (this.settings.defaultTarget === "inbox") {
      return await this.getOrCreateInboxNote();
    }
    return await this.getOrCreateDailyNote();
  }

  getDailyNotesConfig() {
    try {
      const dailyPlugin = this.app.internalPlugins?.getPluginById?.("daily-notes");
      const opts = dailyPlugin?.instance?.options || {};
      return {
        folder: (opts.folder || "").trim(),
        format: (opts.format || "YYYY-MM-DD").trim()
      };
    } catch (_) {
      return { folder: "", format: "YYYY-MM-DD" };
    }
  }

  async ensureFolderExists(folderPath) {
    const clean = normalizePath(folderPath);
    if (!clean || clean === "/") return;
    if (!(await this.app.vault.adapter.exists(clean))) {
      await this.app.vault.createFolder(clean);
    }
  }

  async getOrCreateDailyNote() {
    const { folder, format } = this.getDailyNotesConfig();
    const filename = `${moment().format(format)}.md`;
    const fullPath = normalizePath(folder ? `${folder}/${filename}` : filename);
    const existing = this.app.vault.getAbstractFileByPath(fullPath);
    if (existing instanceof TFile) return existing;
    if (folder) await this.ensureFolderExists(folder);
    return await this.app.vault.create(fullPath, `# ${moment().format(format)}\n\n`);
  }

  async getOrCreateInboxNote() {
    const rawPath = (this.settings.inboxPath || "Inbox.md").trim() || "Inbox.md";
    const fullPath = normalizePath(rawPath.endsWith(".md") ? rawPath : `${rawPath}.md`);
    const existing = this.app.vault.getAbstractFileByPath(fullPath);
    if (existing instanceof TFile) return existing;
    const parts = fullPath.split("/");
    if (parts.length > 1) {
      await this.ensureFolderExists(parts.slice(0, -1).join("/"));
    }
    return await this.app.vault.create(fullPath, "# Inbox\n\n");
  }

  async appendQuickCapture(text, target = "daily") {
    const file = target === "inbox"
      ? await this.getOrCreateInboxNote()
      : await this.getOrCreateDailyNote();

    let entry = text;
    if (this.settings.prependTimestamp) {
      const ts = moment().format(this.settings.timestampFormat || "HH:mm");
      entry = `- ${ts} ${text}`;
    }

    const heading = (this.settings.dailyNoteHeading || "").trim();

    await this.app.vault.process(file, (data) => {
      if (!heading) {
        const sep = data.endsWith("\n") || data.length === 0 ? "" : "\n";
        return `${data}${sep}${entry}\n`;
      }
      const lines = data.split("\n");
      const headingIdx = lines.findIndex((l) => l.trim() === heading);
      if (headingIdx === -1) {
        const sep = data.endsWith("\n") || data.length === 0 ? "\n" : "\n\n";
        return `${data}${sep}${heading}\n${entry}\n`;
      }
      const headingLevel = (heading.match(/^#+/) || [""])[0].length;
      let insertIdx = lines.length;
      for (let i = headingIdx + 1; i < lines.length; i++) {
        const m = lines[i].match(/^(#+)\s/);
        if (m && m[1].length <= headingLevel) {
          insertIdx = i;
          break;
        }
      }
      lines.splice(insertIdx, 0, entry);
      return lines.join("\n");
    });
  }
}

class ObsidianFloatPureSettingTab extends PluginSettingTab {
  constructor(app, plugin) {
    super(app, plugin);
    this.plugin = plugin;
  }

  async copyAndOpenShortcuts(action, label) {
    const uri = `obsidian://float-note?action=${action}`;
    try {
      await navigator.clipboard.writeText(uri);
    } catch (_) {}
    window.open("shortcuts://create-shortcut");
    new Notice(
      `已复制「${label}」链接（${uri}）并打开快捷指令。\n请添加「打开 URL」粘贴链接，并在右上角 ⓘ 中绑定键盘快捷键。`,
      8000
    );
  }

  async copyUri(action, label) {
    const uri = `obsidian://float-note?action=${action}`;
    try {
      await navigator.clipboard.writeText(uri);
      new Notice(`已复制「${label}」触发链接：${uri}`);
    } catch (_) {
      new Notice(`请手动复制：${uri}`);
    }
  }

  openObsidianHotkeys() {
    const setting = this.app.setting;
    if (setting && typeof setting.openTabById === "function") {
      setting.openTabById("hotkeys");
      setTimeout(() => {
        const tab = setting.activeTab;
        if (tab?.searchComponent?.setValue) {
          tab.searchComponent.setValue("ObsidianFloat");
          tab.updateHotkeyVisibility?.();
        }
      }, 60);
    }
  }

  display() {
    const { containerEl } = this;
    containerEl.empty();

    containerEl.createEl("h3", { text: "全局快捷键（macOS 快捷指令一键绑定）" });

    const guide = containerEl.createDiv({ cls: "obsidian-float-shortcut-card" });
    guide.createDiv({
      text: "点击下方「一键新建快捷指令」会自动复制触发链接并拉起 macOS「快捷指令」App："
    });
    guide.createDiv({
      text: "1. 搜索并添加「打开 URL」，粘贴刚复制的链接  →  2. 点击右上角 ⓘ → 勾选「用作快速操作」→ 添加全局键盘快捷键。"
    });
    guide.createDiv({
      text: "浮窗内自带快捷键：⌘\\ 放大/还原尺寸，⌘⇧M 折叠/展开边缘条。"
    });

    const shortcutItems = [
      { action: "toggle", name: "全局显示 / 隐藏悬浮窗", desc: "obsidian://float-note?action=toggle" },
      { action: "collapse", name: "全局折叠 / 展开边缘条", desc: "obsidian://float-note?action=collapse" },
      { action: "zoom", name: "全局放大 / 还原悬浮窗", desc: "obsidian://float-note?action=zoom" },
      { action: "capture", name: "全局快速记录弹窗", desc: "obsidian://float-note?action=capture" }
    ];

    for (const item of shortcutItems) {
      new Setting(containerEl)
        .setName(item.name)
        .setDesc(item.desc)
        .addButton((btn) =>
          btn
            .setButtonText("一键新建快捷指令")
            .setCta()
            .onClick(() => this.copyAndOpenShortcuts(item.action, item.name))
        )
        .addButton((btn) =>
          btn
            .setButtonText("复制链接")
            .onClick(() => this.copyUri(item.action, item.name))
        );
    }

    new Setting(containerEl)
      .setName("Obsidian 应用内快捷键")
      .setDesc("快速跳转到 Obsidian 快捷键页面配置应用内命令热键")
      .addButton((btn) =>
        btn.setButtonText("打开快捷键设置").onClick(() => this.openObsidianHotkeys())
      );

    containerEl.createEl("h3", { text: "悬浮窗与笔记行为" });

    new Setting(containerEl)
      .setName("默认打开的笔记")
      .setDesc("首次呼出悬浮窗时自动打开的笔记目标")
      .addDropdown((dd) =>
        dd
          .addOption("daily", "今日日记")
          .addOption("inbox", "收集箱")
          .addOption("active", "当前活动笔记")
          .setValue(this.plugin.settings.defaultTarget)
          .onChange(async (value) => {
            this.plugin.settings.defaultTarget = value;
            await this.plugin.saveSettings();
          })
      );

    new Setting(containerEl)
      .setName("收集箱文件路径")
      .addText((text) =>
        text
          .setPlaceholder("Inbox.md")
          .setValue(this.plugin.settings.inboxPath)
          .onChange(async (value) => {
            this.plugin.settings.inboxPath = value;
            await this.plugin.saveSettings();
          })
      );

    new Setting(containerEl)
      .setName("快速记录追加标题（可选）")
      .setDesc("如 ## 随手记，留空则追加到文件末尾")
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
        toggle.setValue(this.plugin.settings.prependTimestamp).onChange(async (value) => {
          this.plugin.settings.prependTimestamp = value;
          await this.plugin.saveSettings();
        })
      );

    new Setting(containerEl)
      .setName("窗口置顶（Always on Top）")
      .setDesc("悬浮在其他应用窗口上方")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.alwaysOnTop).onChange(async (value) => {
          this.plugin.settings.alwaysOnTop = value;
          await this.plugin.saveSettings();
        })
      );

    new Setting(containerEl)
      .setName("跨桌面与全屏空间可见")
      .setDesc("在 macOS 全屏应用和其他桌面空间上保持悬浮可见")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.visibleOnAllWorkspaces).onChange(async (value) => {
          this.plugin.settings.visibleOnAllWorkspaces = value;
          await this.plugin.saveSettings();
        })
      );

    new Setting(containerEl)
      .setName("窗口不透明度")
      .setDesc(`当前：${Math.round(this.plugin.settings.opacity * 100)}%`)
      .addSlider((slider) =>
        slider
          .setLimits(0.6, 1.0, 0.02)
          .setValue(this.plugin.settings.opacity)
          .setDynamicTooltip()
          .onChange(async (value) => {
            this.plugin.settings.opacity = value;
            await this.plugin.saveSettings();
          })
      );
  }
}

module.exports = ObsidianFloatPurePlugin;
