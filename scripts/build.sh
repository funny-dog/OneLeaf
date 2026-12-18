#!/usr/bin/env bash
set -euo pipefail

# 构建、签名并打包 OneLeaf 到 build/（仅支持 Apple Silicon arm64，macOS 13+）。
# 默认不改动仓库根目录的发布产物，也不自动覆盖安装 /Applications/OneLeaf.app。
# 如需生成可直接上传的发布件，传入环境变量：RELEASE=1 bash scripts/build.sh

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

PLIST_PATH="$PROJECT_DIR/Resources/Info.plist"
ENTITLEMENTS_PATH="$PROJECT_DIR/Resources/OneLeaf.entitlements"
[ -f "$PLIST_PATH" ] || { echo "错误：找不到 $PLIST_PATH" >&2; exit 1; }
[ -f "$ENTITLEMENTS_PATH" ] || { echo "错误：找不到 $ENTITLEMENTS_PATH" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST_PATH")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST_PATH")"
STAGE_DIR="$PROJECT_DIR/build/dmg-stage"
APP_DIR="$STAGE_DIR/OneLeaf.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "=== 1. 编译 OneLeaf v${VERSION} (${BUILD_NUMBER}) (Release / arm64) ==="
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
[ -x "$BIN_DIR/OneLeaf" ] || { echo "错误：未找到可执行文件 $BIN_DIR/OneLeaf" >&2; exit 1; }
ARCHS="$(lipo -archs "$BIN_DIR/OneLeaf" 2>/dev/null || true)"
if [ "$ARCHS" != "arm64" ]; then
  echo "错误：可执行文件架构应为 arm64，实际为：${ARCHS:-unknown}" >&2
  exit 1
fi

echo "=== 2. 组装 App Bundle ==="
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/OneLeaf" "$MACOS_DIR/OneLeaf"
chmod +x "$MACOS_DIR/OneLeaf"
strip -x "$MACOS_DIR/OneLeaf" || true

cp "$PLIST_PATH" "$CONTENTS_DIR/Info.plist"
echo -n "APPL????" > "$CONTENTS_DIR/PkgInfo"
cp -R "$PROJECT_DIR/Resources/zh-Hans.lproj" "$RESOURCES_DIR/"
cp -R "$PROJECT_DIR/Resources/en.lproj" "$RESOURCES_DIR/"

echo "生成 AppIcon.icns..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"
[ -s "$RESOURCES_DIR/AppIcon.icns" ] || { echo "错误：AppIcon.icns 生成失败" >&2; exit 1; }

echo "=== 3. 代码签名 ==="
SIGN_IDENTITY_NAME="${ONELEAF_SIGN_IDENTITY:-OneLeaf Self-Signed}"
identities="$(security find-identity -p codesigning ${ONELEAF_KEYCHAIN:+"$ONELEAF_KEYCHAIN"} 2>/dev/null || true)"
if [[ "$identities" == *"\"$SIGN_IDENTITY_NAME\""* ]]; then
  SIGN_IDENTITY="$SIGN_IDENTITY_NAME"
  echo "使用证书签名：$SIGN_IDENTITY"
elif [ "${RELEASE:-0}" = "1" ]; then
  echo "错误：未找到签名证书「${SIGN_IDENTITY_NAME}」。发版严禁使用 ad-hoc 签名！请先执行 bash scripts/setup-signing.sh" >&2
  exit 1
else
  SIGN_IDENTITY="-"
  echo "警告：未找到签名证书「${SIGN_IDENTITY_NAME}」，退回 ad-hoc 签名（仅限本地调试）。发布前请先运行 bash scripts/setup-signing.sh" >&2
fi

if [ -n "${ONELEAF_KEYCHAIN:-}" ]; then
  codesign -s "$SIGN_IDENTITY" --keychain "$ONELEAF_KEYCHAIN" --force -o runtime --entitlements "$ENTITLEMENTS_PATH" "$APP_DIR"
else
  codesign -s "$SIGN_IDENTITY" --force -o runtime --entitlements "$ENTITLEMENTS_PATH" "$APP_DIR"
fi

# 硬校验：签名有效且启用了 Hardened Runtime
codesign --verify --strict "$APP_DIR"
sig_info="$(codesign -dv "$APP_DIR" 2>&1)"
if [[ "$sig_info" != *"flags="*"runtime"* ]]; then
  echo "错误：$APP_DIR 未启用 Hardened Runtime" >&2
  exit 1
fi
echo "签名规则：$(codesign -d -r- "$APP_DIR" 2>&1 | sed -n 's/.*designated => //p')"

echo "=== 4. 创建 Applications 软链接与确定性 DMG 布局 ==="
ln -shf /Applications "$STAGE_DIR/Applications"

# 生成确定性 .DS_Store，固定 DMG 窗口尺寸与左右图标居中位置，避免依赖 Finder AppleScript
python3 - "$STAGE_DIR/.DS_Store" <<'PY'
import plistlib
import struct
import sys

out_path = sys.argv[1]

def encode_record(fname, rtype, dtype, payload):
    f_utf16 = fname.encode("utf-16-be")
    out = struct.pack(">I", len(fname)) + f_utf16 + rtype.encode("ascii") + dtype.encode("ascii")
    if dtype == "blob":
        return out + struct.pack(">I", len(payload)) + payload
    if dtype == "type":
        return out + payload
    if dtype == "long":
        return out + struct.pack(">I", payload)
    raise ValueError(dtype)

bwsp = plistlib.dumps({
    "ContainerShowSidebar": False,
    "ShowPathbar": False,
    "ShowSidebar": False,
    "ShowStatusBar": False,
    "ShowTabView": False,
    "ShowToolbar": False,
    "WindowBounds": "{{200, 340}, {540, 320}}",
}, fmt=plistlib.FMT_BINARY)

icvp = plistlib.dumps({
    "arrangeBy": "none",
    "backgroundColorBlue": 1.0,
    "backgroundColorGreen": 1.0,
    "backgroundColorRed": 1.0,
    "backgroundType": 0,
    "gridOffsetX": 0.0,
    "gridOffsetY": 0.0,
    "gridSpacing": 100.0,
    "iconSize": 112.0,
    "labelOnBottom": True,
    "scrollPositionX": 0.0,
    "scrollPositionY": 0.0,
    "showIconPreview": True,
    "showItemInfo": False,
    "textSize": 13.0,
    "viewOptionsVersion": 1,
}, fmt=plistlib.FMT_BINARY)

positions = {
    "OneLeaf.app": (150, 132),
    "Applications": (390, 132),
}

records = [
    (".", "bwsp", "blob", bwsp),
    (".", "icvp", "blob", icvp),
    (".", "vSrn", "long", 1),
    (".", "vstl", "type", b"icnv"),
]
for name, (x, y) in positions.items():
    records.append((name, "Iloc", "blob", struct.pack(">IIHHHH", x, y, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF)))
records.sort(key=lambda r: (r[0].lower(), r[1]))

leaf = bytearray(0x800)
struct.pack_into(">II", leaf, 0, 0, len(records))
p = 8
for r in records:
    enc = encode_record(*r)
    leaf[p:p + len(enc)] = enc
    p += len(enc)
assert p <= len(leaf), f".DS_Store leaf overflow: {p}"

dsdb = bytearray(0x20)
struct.pack_into(">IIIII", dsdb, 0, 2, 0, len(records), 1, 0x1000)

root = bytearray(0x800)
q = 0
struct.pack_into(">II", root, q, 3, 0); q += 8
struct.pack_into(">III", root, q, 0x1800 | 11, 0x40 | 5, 0x1000 | 11)
q += 256 * 4
struct.pack_into(">IB", root, q, 1, 4); q += 5
root[q:q + 4] = b"DSDB"; q += 4
struct.pack_into(">I", root, q, 1); q += 4
freelists = {5: [0x20, 0x60], 7: [0x80], 8: [0x100], 9: [0x200], 10: [0x400], 11: [0x800]}
for exp in range(13, 31):
    freelists[exp] = [1 << exp]
for exp in range(32):
    addrs = freelists.get(exp, [])
    struct.pack_into(">I", root, q, len(addrs)); q += 4
    for a in addrs:
        struct.pack_into(">I", root, q, a); q += 4

buf = bytearray(0x2000)
buf[0:4] = b"Bud1"
struct.pack_into(">IIII", buf, 4, 0x1800, 0x800, 0x1800, 0x100b)
buf[0x40:0x60] = dsdb
buf[0x1000:0x1800] = leaf
buf[0x1800:0x2000] = root
with open(out_path, "wb") as f:
    f.write(b"\x00\x00\x00\x01" + bytes(buf))
PY

echo "=== 5. 打包 DMG 与 ZIP ==="
mkdir -p "$PROJECT_DIR/build"
DMG_PATH="$PROJECT_DIR/build/OneLeaf-$VERSION.dmg"
ZIP_PATH="$PROJECT_DIR/build/OneLeaf-v$VERSION.zip"
DMG_SHA_PATH="$PROJECT_DIR/build/OneLeaf.dmg.sha256"
ZIP_SHA_PATH="$PROJECT_DIR/build/OneLeaf-v$VERSION.zip.sha256"
rm -f "$DMG_PATH" "$ZIP_PATH" "$ZIP_SHA_PATH" "$DMG_SHA_PATH"

hdiutil create -volname "OneLeaf" -srcfolder "$STAGE_DIR" -ov -format UDZO -imagekey zlib-level=9 "$DMG_PATH"

(cd "$STAGE_DIR" && zip -ry "$ZIP_PATH" OneLeaf.app)
(cd "$PROJECT_DIR/build" && shasum -a 256 "OneLeaf-v$VERSION.zip" > "OneLeaf-v$VERSION.zip.sha256")
(cd "$PROJECT_DIR/build" && shasum -a 256 "OneLeaf-$VERSION.dmg" > "OneLeaf.dmg.sha256")

if [ "${RELEASE:-0}" = "1" ]; then
  echo "=== 6. 复制发布件到仓库根目录（RELEASE=1）==="
  rm -f "$PROJECT_DIR"/OneLeaf-v*.zip "$PROJECT_DIR"/OneLeaf-v*.zip.sha256
  cp "$DMG_PATH" "$PROJECT_DIR/OneLeaf.dmg"
  cp "$ZIP_PATH" "$PROJECT_DIR/OneLeaf-v$VERSION.zip"
  cp "$ZIP_SHA_PATH" "$PROJECT_DIR/OneLeaf-v$VERSION.zip.sha256"
  (cd "$PROJECT_DIR" && shasum -a 256 "OneLeaf.dmg" > "OneLeaf.dmg.sha256")
  echo "发布件：OneLeaf.dmg / OneLeaf.dmg.sha256 / OneLeaf-v$VERSION.zip（含 .sha256）"
else
  echo "提示：本次为本地验证构建，仓库根目录的发布件未被改动；需要发布件请用 RELEASE=1 bash scripts/build.sh"
fi

echo "=== 构建完成！==="
echo "App 产物: $APP_DIR"
echo "DMG 产物: $DMG_PATH"
echo "ZIP 产物: $ZIP_PATH"
echo "SHA256:  $ZIP_SHA_PATH"
echo "SHA256:  $DMG_SHA_PATH"
du -sh "$APP_DIR" "$DMG_PATH" "$ZIP_PATH"
