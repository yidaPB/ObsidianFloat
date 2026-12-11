# ObsidianFloat (Pure Plugin 原型)

纯 Obsidian 桌面端插件实现的悬浮置顶笔记窗，无需安装独立原生 App，直接复用 Obsidian 原生编辑器（无外部文件冲突，天然支持双链、实时预览、粘贴图片到 Vault 附件目录）。

## 核心功能
- **置顶悬浮小窗**：基于 Obsidian Popout 窗口与内置窗口属性，支持窗口置顶、跨桌面/全屏悬浮与自定义透明度。
- **顶部快捷控制条**：一键切换「今日日记 / 收集箱 / 快速记录」、置顶开关、**放大/还原窗口**、**折叠为边缘条**、隐藏。
- **零冲突快速记录**：命令面板或按钮唤出快速追加弹窗，自动按日记配置或收集箱路径写入（支持指定标题与时间戳）。
- **外部呼出协议**：注册 `obsidian://float-note?action=toggle`（支持 `toggle` / `daily` / `inbox` / `collapse` / `zoom` / `capture`），可配合 macOS「快捷指令」绑定全局快捷键。

## 本地安装试用

```bash
cp -R "/Users/jason/obsidian插件/obsidian-float-plugin" "<你的Vault路径>/.obsidian/plugins/obsidian-float-pure"
```

在 Obsidian **设置 → 第三方插件** 中开启 **ObsidianFloat (Pure Plugin)**，点击左侧边栏图钉图标或执行命令面板 `ObsidianFloat: 显示 / 隐藏悬浮窗` 即可体验。
