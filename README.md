<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="ObsidianFloat Icon" />
</p>

<h1 align="center">ObsidianFloat</h1>

<p align="center">
  <strong>不用切屏、不用切回 Obsidian，在任何全屏窗口之上随时写笔记。</strong><br/>
  轻量级原生 macOS 悬浮 Markdown 笔记应用（Swift 6 · macOS 14+ · Apple Silicon & Intel Universal）
</p>

## 为什么做 ObsidianFloat？

在浏览器查资料、全屏看教程或写代码时，想记一条灵感往往要 `⌘Tab` 切回 Obsidian——macOS 整屏 Space 滑动动画会瞬间打断心流。

**ObsidianFloat** 是一个仅约 **1.8 MB** 的原生 macOS 菜单栏悬浮窗应用：直接读写你本地 Obsidian Vault 里的 `.md` 文件，**无需打开或激活 Obsidian**，即可在任意普通窗口与全屏应用上方无缝记录。

## 核心特性

### 1. 原生无感悬浮，绝不打断心流
- **覆盖全屏应用**：基于原生 `NSPanel` 构建，跨桌面 Space 与全屏窗口直接呼出，不触发切屏动画。
- **始终置顶 + 透明度可调**：边看底层资料边对照记录，可自由拖拽调整窗口尺寸并自动记忆。
- **一键收起边缘胶囊**：写完一键缩成屏幕边缘小胶囊条，需要时点击最右侧展开按钮或双击胶囊瞬间恢复。

### 2. 双模式工作流：闪念速记 & 实时编辑
- **速记模式（Quick Capture）**：随手记录想法，按下 `⌘↩` 自动带上时间戳，精准追加到**今日日记**（自动读取 `.obsidian/daily-notes.json` 规则与模板）或**收集箱**的指定标题下方。
- **实时编辑（Live Mode）**：`⌘O` 快速搜索、打开或新建 Vault 里的任意笔记，编辑内容自动防抖落盘；检测到外部（如 Obsidian）同时修改时，支持自动重载或**三方行级合并**，保留双方更改。

### 3. 贴近 Obsidian 原生的编辑体验
- **双链与标签补全**：输入 `[[` 秒出笔记联想列表，输入 `#` 补全标签，支持中英文模糊匹配。
- **截图与附件直存**：`⌘V` 粘贴剪贴板截图（兼容系统截图与微信截图）或直接拖入图片/文件，自动保存到 Vault 附件目录并插入 `![[...]]`。
- **轻量 Markdown 编辑**：增量语法高亮、待办复选框切换（`⌘⇧L`）、有序/无序列表自动续行（支持在列表项中间回车拆分并自动顺延重排后续编号）。
- **两阶段极速索引**：首次启动自动识别本地与 iCloud Obsidian Vault 并引导确认；文件名毫秒级建索引，标签在后台低优先级增量提取。

### 4. 可选 Obsidian 伴侣插件
仓库内附带 `obsidian-plugin/`，支持通过 `obsidianfloat://` URL Scheme 一键把 Obsidian 里的 Vault 路径、日记标题、附件目录等配置同步到浮窗，或在 Obsidian 中直接呼出当前笔记到浮窗继续编辑。

## 默认快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥⇧Space` | 全局显示 / 隐藏浮窗（可在设置中自定义） |
| `⌃⌥M`（浮窗内 `⌘⇧M`） | 收起 / 展开为屏幕边缘胶囊条 |
| `⌘↩` | 速记模式下写入今日日记 / 收集箱 |
| `⌘O` / `⌘P` | 打开笔记快速切换器 / 新建笔记 |
| `⌘T` | 插入当前时间戳 |
| `⌘⇧L` | 切换当前行待办复选框 `- [ ]` / `- [x]` |
| `⌘V` / 拖拽 | 粘贴截图或拖入附件到 Vault 附件目录 |
| `[[` / `#` | 触发双链笔记 / 标签自动补全 |
| `⌘,` | 打开设置窗口 |

## 安装方式

1. 前往 [Releases](../../releases) 下载最新的 `ObsidianFloat-*-universal.dmg`（兼容 Apple Silicon 与 Intel，需 **macOS 14+**）。
2. 打开 `.dmg`，将 `ObsidianFloat.app` 拖入 **Applications（应用程序）**。
3. 首次启动若 macOS 提示“无法验证开发者”，在终端执行一次：
   ```bash
   xattr -cr /Applications/ObsidianFloat.app && open /Applications/ObsidianFloat.app
   ```
4. 首次打开后，在引导页确认你的 Obsidian Vault 路径即可开始使用。

## 本地构建与打包

```bash
# 运行核心功能校验（22 项测试）
swift run ObsidianFloatVerify

# 打包 Universal（arm64 + x86_64）的 .app / .zip / .dmg（输出到 dist/）
./scripts/package_release.sh
```

如需更换应用图标，准备一张方形原图后运行：

```bash
./scripts/apply_icon.sh /path/to/your-icon.jpg
```

## 项目结构

```text
├── Sources/
│   ├── ObsidianFloatCore/   # Vault 扫描、日记模板解析、三方合并、快捷键与配置模型
│   ├── ObsidianFloat/       # 原生 NSPanel 浮窗、Markdown 编辑器、自动补全与设置界面
│   └── ObsidianFloatVerify/ # 核心逻辑自动化校验工具
├── Resources/               # Info.plist、AppIcon.png / AppIcon.icns
├── scripts/                 # 图标制作（apply_icon.sh / make_icns.sh）与打包脚本
└── obsidian-plugin/         # 可选 Obsidian 伴侣插件源码
```
