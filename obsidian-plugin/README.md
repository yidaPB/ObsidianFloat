# ObsidianFloat Companion (Obsidian 伴侣插件)

配合原生 macOS 应用 `ObsidianFloat.app` 使用的轻量伴侣插件，支持：
- 检测并一键安装 / 启动 `ObsidianFloat.app`（支持从插件目录随附的 `ObsidianFloat.app` / `ObsidianFloat.zip` 或远程 `.zip` Release 地址自动安装到 `/Applications/`）。
- 一键将当前 Obsidian Vault 路径、日记规则、附件目录与收集箱配置同步到 `ObsidianFloat.app`（通过 `obsidianfloat://sync-config`）。
- 在 Obsidian 命令面板中直接呼出浮窗或将当前笔记发送到浮窗实时编辑。

## 本地安装到 Obsidian Vault

将整个 `obsidian-plugin` 文件夹复制到你的 Vault 插件目录并启用即可（无需 `npm install`）：

```bash
cp -R obsidian-plugin "<你的Vault路径>/.obsidian/plugins/obsidian-float-companion"
```

然后在 Obsidian 中打开 **设置 → 第三方插件 → 开启 ObsidianFloat Companion**。
