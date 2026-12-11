#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ObsidianFloat"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_STAGING="$BUILD_DIR/dmg-staging"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

cd "$ROOT_DIR"

echo "1/4 Building arm64 & x86_64 release binaries..."
swift build -c release --triple arm64-apple-macosx14.0 --disable-sandbox
swift build -c release --triple x86_64-apple-macosx14.0 --disable-sandbox

ARM64_BIN="$(swift build -c release --triple arm64-apple-macosx14.0 --disable-sandbox --show-bin-path)/$APP_NAME"
X64_BIN="$(swift build -c release --triple x86_64-apple-macosx14.0 --disable-sandbox --show-bin-path)/$APP_NAME"

echo "2/4 Assembling Universal $APP_NAME.app..."
rm -rf "$APP_BUNDLE" "$DMG_STAGING"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$DIST_DIR"

lipo -create "$ARM64_BIN" "$X64_BIN" -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "3/4 Creating .zip archive..."
ZIP_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-universal.zip"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "4/4 Creating .dmg installer..."
DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-universal.dmg"
rm -f "$DMG_PATH"

if command -v create-dmg >/dev/null 2>&1; then
  mkdir -p "$DMG_STAGING"
  cp -R "$APP_BUNDLE" "$DMG_STAGING/"
  ICON_ARG=()
  if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    ICON_ARG=(--volicon "$ROOT_DIR/Resources/AppIcon.icns")
  fi
  if create-dmg \
    --volname "$APP_NAME $VERSION" \
    "${ICON_ARG[@]}" \
    --window-pos 200 120 \
    --window-size 600 380 \
    --icon-size 110 \
    --icon "$APP_NAME.app" 165 185 \
    --hide-extension "$APP_NAME.app" \
    --app-drop-link 435 185 \
    "$DMG_PATH" \
    "$DMG_STAGING"; then
    echo "DMG created via create-dmg: $DMG_PATH"
  else
    echo "Skipped .dmg (create-dmg requires non-sandboxed Terminal)."
    rm -f "$DMG_PATH"
  fi
else
  mkdir -p "$DMG_STAGING"
  cp -R "$APP_BUNDLE" "$DMG_STAGING/"
  ln -s /Applications "$DMG_STAGING/Applications"
  if hdiutil create -volname "$APP_NAME $VERSION" \
    -srcfolder "$DMG_STAGING" \
    -ov -format UDZO \
    "$DMG_PATH" 2>/dev/null; then
    echo "DMG created via hdiutil: $DMG_PATH"
  else
    echo "Skipped .dmg (hdiutil requires non-sandboxed Terminal). Run scripts/package_release.sh in Terminal to build .dmg."
    rm -f "$DMG_PATH"
  fi
fi

rm -rf "$DMG_STAGING"

(
  cd "$DIST_DIR"
  FILES=("${APP_NAME}-${VERSION}-universal.zip")
  [[ -f "${APP_NAME}-${VERSION}-universal.dmg" ]] && FILES+=("${APP_NAME}-${VERSION}-universal.dmg")
  shasum -a 256 "${FILES[@]}" > SHA256SUMS.txt
)

echo "Done! Artifacts in $DIST_DIR:"
ls -lh "$DIST_DIR"
