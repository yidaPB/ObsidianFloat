#!/usr/bin/env bash
set -euo pipefail

# 本地一键构建 Universal .dmg / .zip 并通过 gh CLI 直接发布到 GitHub Releases（绕过 GitHub Actions macOS 队列拥堵）

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
TAG="v${VERSION}"
DIST_DIR="$ROOT_DIR/dist"

echo "=================================================="
echo "  本地打包并直传 GitHub Release: ${TAG}"
echo "=================================================="

./scripts/package_release.sh

DMG_FILE="$DIST_DIR/ObsidianFloat-${VERSION}-universal.dmg"
ZIP_FILE="$DIST_DIR/ObsidianFloat-${VERSION}-universal.zip"
SHA_FILE="$DIST_DIR/SHA256SUMS.txt"

if [[ ! -f "$DMG_FILE" ]]; then
  echo "❌ 未生成 $DMG_FILE，请确认在系统终端中运行本脚本。" >&2
  exit 1
fi

NOTES_FILE="$(mktemp)"
trap 'rm -f "$NOTES_FILE"' EXIT

cat << EOF > "$NOTES_FILE"
## ObsidianFloat ${TAG} — macOS 通用版（Apple Silicon + Intel，macOS 14+）

### 本次更新亮点
- **修复跨窗口中文输入法重置问题**：重构无激活悬浮面板焦点边界并新增原生输入法状态快照与恢复，在浮窗与其它工作窗口来回切换时始终保持原有的简体中文/英文输入状态。
- **重构快速切换器（\`⌘O\`）**：采用原生 AppKit 搜索框桥接与稳定行标识，在全屏浏览器等非激活场景下依然秒级聚焦过滤、支持 \`⌘V\` 粘贴搜索。
- **交互细节打磨**：简化左下角速记目标切换为单层直选菜单（今日日记 / 收集箱），优化光标经过 \`#标签\` 时的弹窗触发逻辑，并保持四边四角加宽缩放热区。

### 安装与首次打开
1. 下载下方 **\`ObsidianFloat-${VERSION}-universal.dmg\`**（推荐）或 \`.zip\`，将 \`ObsidianFloat.app\` 拖入 **Applications（应用程序）**。
2. 首次打开若 macOS 提示“无法验证开发者”，在终端执行一次放行命令即可：
   \`\`\`bash
   xattr -cr /Applications/ObsidianFloat.app && open /Applications/ObsidianFloat.app
   \`\`\`

### 常用快捷键
- \`⌥⇧Space\`：全局显示 / 隐藏浮窗（支持自定义）
- \`⌃⌥M\`：全局收起 / 展开屏幕边缘迷你胶囊（浮窗内 \`⌘⇧M\`）
- \`⌘O\` / \`⌘P\`：快速搜索切换或新建 Vault 笔记
- \`⌘↩\`：快速追加模式下附带时间戳写入今日日记或收集箱
EOF

echo "🚀 正在上传安装包到 GitHub Release (${TAG})..."
if /opt/homebrew/bin/gh release view "$TAG" >/dev/null 2>&1; then
  /opt/homebrew/bin/gh release upload "$TAG" "$DMG_FILE" "$ZIP_FILE" "$SHA_FILE" --clobber
  /opt/homebrew/bin/gh release edit "$TAG" --title "ObsidianFloat ${TAG}" --notes-file "$NOTES_FILE"
else
  /opt/homebrew/bin/gh release create "$TAG" "$DMG_FILE" "$ZIP_FILE" "$SHA_FILE" \
    --title "ObsidianFloat ${TAG}" \
    --notes-file "$NOTES_FILE"
fi

echo ""
echo "🎉 发布成功！Release 地址："
/opt/homebrew/bin/gh release view "$TAG" --json url -q .url || true
