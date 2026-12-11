# ObsidianFloat

轻量级原生 macOS 悬浮 Markdown 笔记应用（Swift 6 / macOS 14+），直接读写本地 Obsidian Vault，无需启动或激活 Obsidian 主窗口，即可在任意全屏应用上方随时记录与编辑。

## 核心特性
- **原生无感悬浮**：基于 `NSPanel` 菜单栏常驻，支持跨桌面与全屏空间悬浮、一键折叠为屏幕边缘条、一键放大/还原尺寸。
- **双模式工作流**：支持 **快速记录（Quick Capture）** 追加到今日日记 / 收集箱，以及 **实时编辑（Live Mode）** 直接读写任意 Vault 笔记。
- **智能冲突处理**：检测 Obsidian 或外部修改，支持自动重载、三方行级合并保留双方更改。
- **图片粘贴与拖拽**：支持剪贴板截图、文件复制与拖拽直接保存到 Vault 附件目录并插入 Markdown / Wikilink 引用。
- **Obsidian 伴侣插件支持**：支持 `obsidianfloat://` URL Scheme，可通过 `obsidian-plugin/` 同步 Vault 与基础配置。

## 默认快捷键
- `⌥⇧Space`：全局显示 / 隐藏浮窗（可在设置中自定义）
- `⌃⌥M`：全局折叠 / 展开边缘条（浮窗内 `⌘⇧M`）
- `⌘\`：放大 / 还原浮窗尺寸
- `⌘O` / `⌘P`：快速切换笔记
- `⌘⇧L`：切换待办复选框
- `⌘T`：插入时间戳

## 安装方式
1. 前往 [Releases](../../releases) 下载最新的 `ObsidianFloat-*-universal.dmg`（支持 Apple Silicon 与 Intel Mac，需 macOS 14+）。
2. 将 `ObsidianFloat.app` 拖入 **Applications（应用程序）**。
3. 首次打开若 macOS 提示未验证开发者，在终端执行一次：
   ```bash
   xattr -cr /Applications/ObsidianFloat.app && open /Applications/ObsidianFloat.app
   ```

## 本地构建与打包
```bash
# 运行核心校验
swift run ObsidianFloatVerify

# 打包通用架构 .app / .zip / .dmg（输出到 dist/）
./scripts/package_release.sh
```
