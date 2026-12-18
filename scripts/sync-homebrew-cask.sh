#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

fail() {
  echo "错误：$*" >&2
  exit 1
}

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PROJECT_DIR/Resources/Info.plist")"
fi
VERSION="${VERSION#v}"

SHA256="${2:-}"
if [ -z "$SHA256" ]; then
  if [ -f "$PROJECT_DIR/OneLeaf-v${VERSION}.zip.sha256" ]; then
    SHA256="$(awk '{print $1}' "$PROJECT_DIR/OneLeaf-v${VERSION}.zip.sha256")"
  elif [ -f "$PROJECT_DIR/build/OneLeaf-v${VERSION}.zip.sha256" ]; then
    SHA256="$(awk '{print $1}' "$PROJECT_DIR/build/OneLeaf-v${VERSION}.zip.sha256")"
  elif [ -f "$PROJECT_DIR/OneLeaf-v${VERSION}.zip" ]; then
    SHA256="$(shasum -a 256 "$PROJECT_DIR/OneLeaf-v${VERSION}.zip" | awk '{print $1}')"
  elif command -v gh >/dev/null 2>&1; then
    SHA256="$(gh release view "v$VERSION" --repo "funny-dog/OneLeaf" --json assets -q ".assets[] | select(.name == \"OneLeaf-v${VERSION}.zip\") | .digest" 2>/dev/null || true)"
    SHA256="${SHA256#sha256:}"
  fi
fi

[ -n "$SHA256" ] || fail "未找到 OneLeaf-v${VERSION}.zip 的 SHA-256 校验和"
[[ "$SHA256" =~ ^[0-9a-fA-F]{64}$ ]] || fail "非法的 SHA-256: $SHA256"

TAP_DIR="$(brew --repository funny-dog/tap 2>/dev/null || true)"
if [ -z "$TAP_DIR" ] || [ ! -d "$TAP_DIR" ]; then
  TAP_DIR="/opt/homebrew/Library/Taps/funny-dog/homebrew-tap"
fi
[ -d "$TAP_DIR" ] || fail "找不到 Homebrew Tap 目录：$TAP_DIR"

CASK_FILE="$TAP_DIR/Casks/oneleaf.rb"
if [ ! -f "$CASK_FILE" ] && [ -f "$PROJECT_DIR/packaging/homebrew/oneleaf.rb" ]; then
  cp "$PROJECT_DIR/packaging/homebrew/oneleaf.rb" "$CASK_FILE"
fi
[ -f "$CASK_FILE" ] || fail "找不到 Cask 文件：$CASK_FILE"

echo "=== 同步 Homebrew Cask ==="
echo "Tap 路径: $TAP_DIR"
echo "版本: $VERSION"
echo "ZIP SHA-256: $SHA256"

git -C "$TAP_DIR" fetch --quiet origin main
git -C "$TAP_DIR" pull --ff-only origin main

python3 - "$CASK_FILE" "$VERSION" "$SHA256" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
version = sys.argv[2]
sha256 = sys.argv[3]

content = path.read_text(encoding="utf-8")
new_content, n_v = re.subn(r'^  version "[^"]+"$', f'  version "{version}"', content, flags=re.M)
assert n_v == 1, "未找到或无法唯一匹配 version 字段"

new_content, n_s = re.subn(r'^  sha256 (?:"[^"]+"|:no_check)$', f'  sha256 "{sha256}"', new_content, flags=re.M)
assert n_s == 1, "未找到或无法唯一匹配 sha256 字段"

path.write_text(new_content, encoding="utf-8")
print(f"已更新 {path} 为版本 {version}")
PY

echo "校验 Cask style..."
HOMEBREW_NO_AUTO_UPDATE=1 brew style --cask funny-dog/tap/oneleaf
echo "校验 Cask audit..."
HOMEBREW_NO_AUTO_UPDATE=1 brew audit --cask funny-dog/tap/oneleaf
echo "校验 Cask fetch..."
HOMEBREW_NO_AUTO_UPDATE=1 brew fetch --cask funny-dog/tap/oneleaf

if [ -n "$(git -C "$TAP_DIR" status --porcelain)" ]; then
  git -C "$TAP_DIR" add Casks/oneleaf.rb
  git -C "$TAP_DIR" commit -m "chore: 更新 OneLeaf 到 $VERSION"
  git -C "$TAP_DIR" push origin main
  echo "Tap 提交已推送到 origin/main"
else
  echo "Cask 内容未发生改变，跳过提交"
fi

if [ -n "${ONELEAF_LOCAL_TAP_DIR:-}" ] && [ -d "$ONELEAF_LOCAL_TAP_DIR" ] && [ "$ONELEAF_LOCAL_TAP_DIR" != "$TAP_DIR" ]; then
  git -C "$ONELEAF_LOCAL_TAP_DIR" pull --ff-only origin main 2>/dev/null || true
  echo "本地 checkout $ONELEAF_LOCAL_TAP_DIR 已同步"
fi

echo "Homebrew Cask 同步完成：funny-dog/tap/oneleaf (v$VERSION)"
