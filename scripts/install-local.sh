#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$PROJECT_DIR/build/dmg-stage/OneLeaf.app"
TARGET="/Applications/OneLeaf.app"

if [ ! -d "$APP_BUNDLE" ]; then
  bash "$PROJECT_DIR/scripts/build.sh"
fi

if pgrep -x OneLeaf >/dev/null 2>&1; then
  echo "==> 正在退出当前运行的 OneLeaf..."
  osascript -e 'tell application id "io.oneleaf.app" to quit' >/dev/null 2>&1 || killall OneLeaf >/dev/null 2>&1 || true
  for _ in {1..20}; do
    pgrep -x OneLeaf >/dev/null 2>&1 || break
    sleep 0.15
  done
fi

echo "==> 安装 OneLeaf 到 $TARGET..."
rm -rf "$TARGET"
ditto "$APP_BUNDLE" "$TARGET"
codesign --verify --strict "$TARGET"

echo "==> 安装成功："
du -sh "$TARGET"
echo "可执行 open -a OneLeaf 启动应用。"
