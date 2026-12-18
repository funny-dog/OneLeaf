<div align="center">

<img src="docs/images/icon.png" alt="OneLeaf App Icon" width="96" />

# OneLeaf

**随手写，随手画，随手放。等想好了，再决定它们的去处。**

**Write, sketch, and drop freely. Decide where things belong when you're ready.**

免费开源 · 本地优先 · 无账号 · 无遥测 / Free & open source · Local-first · No account · No telemetry

[中文](#中文) · [English](#english) · [架构说明](docs/ARCHITECTURE.md) · [安全说明 / Security](SECURITY.md)

![platform](https://img.shields.io/badge/platform-macOS%2013%2B%20(Apple%20Silicon)-blue)
![license](https://img.shields.io/badge/license-MIT-green)

<br />

<img src="docs/images/hero.png" alt="OneLeaf 主窗口：统一收件箱与纯文本 Markdown 视觉辅助" width="820" />

</div>

---

## 中文

**OneLeaf** 是一款面向 macOS 13+（Apple Silicon）的极轻量、本地优先临时内容收件箱。完全使用原生 Swift / SwiftUI / AppKit / Core Graphics 构建，无第三方运行时依赖，体积仅约 2 MB。

### ✨ 核心特性

- 📥 **统一内容收件箱** —— 文字、可编辑画板、图片与文件均作为独立卡片统一管理；自动生成标题与摘要、支持按类型筛选与实时关键词搜索；自动复用并清理空白草稿。
- ✍️ **随手写** —— 基于原生 `NSTextView` 的纯文本编辑，提供轻量 Markdown 视觉辅助（标题、粗体、引用、列表自动续写、可点击勾选任务清单 `⌘L`、代码块等宽显示、网址点击打开）；复制始终输出纯文本，完整恢复光标位置，支持拖出到访达。
- 🎨 **随手画** —— 基于 Core Graphics 的原生轻量画板，即开即画；支持画笔、文字、箭头、矩形、橡皮擦、撤销/重做与 8 色精选调色板；绘图对象持久化保存，重启后继续编辑；拖出时自动裁剪多余空白并输出 2x 高清 PNG。
- 📎 **随手放** —— 支持直接拖入主窗口，或在非输入态 `⌘V` 粘贴建卡（**绝不在后台监听剪贴板历史**）。拖入的文件和文件夹会复制进 OneLeaf 受管目录（单项上限 50 MB），删除卡片不会影响原文件。
- 🚀 **流畅送出** —— 拖出到访达或其他应用始终采用复制语义并自动安全编号防覆盖；`⌘↩` 一键复制并隐藏窗口、恢复原应用焦点。
- 🔒 **本地与隐私** —— 全部数据保存在 `~/Library/Application Support/OneLeaf/`，无云同步、无遥测；语言与深浅色外观自动跟随系统。
- 🔄 **应用内自动更新** —— 支持手动检查或定时自动更新，安装前严格校验 SHA-256 与固定代码签名证书，失败自动回滚。

### 📸 界面预览

<div align="center">
<table>
  <tr>
    <td align="center" valign="middle" width="50%">
      <img src="docs/images/sketch.png" alt="OneLeaf 原生 Core Graphics 矢量画板" width="420" />
    </td>
    <td align="center" valign="middle" width="50%">
      <img src="docs/images/dark.png" alt="OneLeaf 深色模式外观" width="420" />
    </td>
  </tr>
  <tr>
    <td align="center"><sub>随手画：原生矢量画板，重启后仍可继续编辑</sub></td>
    <td align="center"><sub>原生深色模式：自动跟随 macOS 外观</sub></td>
  </tr>
</table>
</div>

<p align="center">
  <img src="docs/images/settings.png" alt="OneLeaf 偏好设置与软件更新" width="460" />
  <br />
  <sub>偏好设置：全局热键录制、本地数据目录与软件更新</sub>
</p>

### 📥 安装

要求 **macOS 13+（Ventura 及以上）、Apple Silicon（arm64）**。

#### 方式一：Homebrew（推荐）

```bash
brew install --cask funny-dog/tap/oneleaf
```

> Homebrew 安装会移除 `OneLeaf.app` 的隔离属性，跳过 Gatekeeper 首次检查；若希望保留系统首次检查，请使用下方 DMG 安装。Tap 由本项目维护，并非 Homebrew 官方仓库。

#### 方式二：DMG 手动安装

前往 [GitHub Releases](https://github.com/funny-dog/OneLeaf/releases/latest) 下载 `OneLeaf.dmg`，将 `OneLeaf.app` 拖入 `Applications`。

当前版本使用固定自签名证书、未经 Apple 公证，首次打开被系统拦截时，可在 **系统设置 → 隐私与安全性 → 仍要打开** 放行，或执行：

```bash
xattr -dr com.apple.quarantine /Applications/OneLeaf.app
```

#### 方式三：从源码构建

仅需 Xcode Command Line Tools（Swift 5.10+），无需完整 Xcode：

```bash
bash scripts/setup-signing.sh  # 可选（仅首次）：生成固定自签名证书
bash scripts/ci.sh             # 单元测试 + Release 编译 + Plist 与脚本校验
bash scripts/build.sh          # 组装、签名并打包到 build/
bash scripts/install-local.sh  # 安装到 /Applications/OneLeaf.app
```

### 🔄 升级与自动更新

右键菜单栏叶子图标选择 **检查更新…**，或在 **偏好设置 → 软件更新** 手动检查并一键安装；也可以开启 **自动检查并安装更新**（默认关闭，开启后每 6 小时静默检查并在确认无未保存内容后自动更新）。

Homebrew 用户也可以先退出 OneLeaf，再执行：

```bash
brew update
brew upgrade --cask --greedy funny-dog/tap/oneleaf
```

<details>
<summary>自动更新校验机制与 Homebrew 混用说明</summary>

- **完整校验链**：更新前先提交并落盘所有未保存的笔记与画板编辑，随后依次校验压缩包 SHA-256、解压产物 Bundle ID、版本号与最低系统要求，并强制要求与当前运行版本由同一张代码签名证书签发；任一步骤不通过即拒绝安装。
- **备份与自动回滚**：替换前先将旧版本备份为 `OneLeaf.old.app`；若替换或新版启动失败会自动回滚并记录错误，下次启动弹出提示；新版正常完成初始化后自动清理备份与回执。
- **混用 Homebrew 与应用内更新**：应用内更新不会同步 Homebrew 的版本记录，Cask 声明了 `auto_updates true`，常规 `brew upgrade` 会跳过它；选择其中一种更新方式即可。

</details>

### ⌨️ 常用快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌥ Space`（可自定义） | 全局唤起 / 隐藏主窗口 |
| `Esc` | 隐藏窗口（不丢失内容并恢复原应用焦点） |
| `⌘ ↩` | 复制当前内容并隐藏窗口 |
| `⌘ N` | 新建文字 |
| `⌘ ⇧ D` | 新建画板 |
| `⌘ K` / `⌥ ⌘ F` | 聚焦侧栏搜索 |
| `⌘ V`（非输入态） | 粘贴剪贴板内容新建卡片 |
| `⌘ \` | 折叠 / 展开左侧收件箱 |
| `⌘ L` | 文字编辑器中切换任务清单项 |
| `⌘ [` / `⌘ ]` | 切换上一条 / 下一条卡片 |
| `⌘ ⌫` | 删除当前卡片（空草稿直接删除，有内容弹确认） |
| `⌘ ,` | 打开偏好设置 |

> 全局快捷键采用系统原生 Carbon `RegisterEventHotKey`，无需辅助功能权限。

<details>
<summary>本地数据目录与完全卸载</summary>

所有本地数据均保存在 `~/Library/Application Support/OneLeaf/`，可在偏好设置中一键打开。

使用 Homebrew 卸载（保留本地数据）：

```bash
brew uninstall --cask funny-dog/tap/oneleaf
```

彻底清理应用及本地数据（请先备份需要保留的内容）：

```bash
killall OneLeaf 2>/dev/null || true
rm -rf /Applications/OneLeaf.app
rm -rf ~/Library/Application\ Support/OneLeaf
rm -f ~/Library/Preferences/io.oneleaf.app.plist
```

</details>

### 📄 许可证与声明

- 源代码采用 [MIT License](LICENSE)。
- 第三方说明与参考致谢请见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 本项目完全开源免费，无任何付费版本或云端服务。

---

## English

**OneLeaf** is an ultra-lightweight, local-first temporary inbox for macOS 13+ (Apple Silicon). Built natively with Swift, SwiftUI, AppKit, and Core Graphics — zero third-party runtime dependencies, ~2 MB app bundle.

### ✨ Features

- 📥 **Unified Temporary Inbox** — Manage notes, editable sketches, images, and files as individual cards with automatic titles/summaries, type filtering, instant keyword search, and automatic empty-draft cleanup.
- ✍️ **Write Freely** — Native `NSTextView` plain-text editor with subtle Markdown styling (headings, bold, blockquotes, list continuation, clickable checklists `⌘L`, monospace code, clickable links). Copying always outputs plain text; cursor state is restored across launches.
- 🎨 **Sketch Freely** — Native Core Graphics vector canvas ready on open with pen, text, arrow, rectangle, eraser, undo/redo, and an 8-color palette. Objects stay editable across restarts and auto-crop whitespace to crisp 2x PNG on drag-out.
- 📎 **Drop Freely** — Drag files directly into the window or press `⌘V` outside text input to create a card (**never monitors clipboard history in the background**). Imported files/folders are copied into OneLeaf's managed storage (50 MB per item); deleting a card never touches your original files.
- 🚀 **Send Out Smoothly** — Dragging out to Finder or other apps strictly uses copy semantics with safe auto-numbering to prevent overwrites; `⌘↩` copies and hides while restoring focus to your previous app.
- 🔒 **Local & Private** — All data stays in `~/Library/Application Support/OneLeaf/`. No account, no telemetry, no cloud sync.
- 🔄 **Built-In Auto-Updates** — Manual check or optional automatic updates with SHA-256 verification, certificate pinning, version/OS checks, and automatic rollback on failure.

### 📥 Installation

Requires **macOS 13+ (Ventura or later)** on **Apple Silicon (arm64)**.

#### Option 1: Homebrew (Recommended)

```bash
brew install --cask funny-dog/tap/oneleaf
```

> This cask removes `com.apple.quarantine` from `OneLeaf.app` after installation so macOS skips the Gatekeeper first-launch prompt. Install via DMG below if you prefer keeping that check.

#### Option 2: Manual DMG Install

Download `OneLeaf.dmg` from [GitHub Releases](https://github.com/funny-dog/OneLeaf/releases/latest) and drag `OneLeaf.app` into `/Applications`. Because the release is self-signed and not notarized by Apple, allow it under **System Settings → Privacy & Security → Open Anyway**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/OneLeaf.app
```

#### Option 3: Build from Source

```bash
bash scripts/setup-signing.sh  # Optional (first time): create persistent self-signed cert
bash scripts/ci.sh             # Run tests, Release build, plist & script checks
bash scripts/build.sh          # Build, sign, and package DMG/ZIP into build/
bash scripts/install-local.sh  # Install to /Applications/OneLeaf.app
```

### 🔄 Updates

Right-click the menu bar leaf icon and choose **Check for Updates…**, or enable **Automatically check and install updates** in **Settings → Software Updates** (disabled by default; checks every 6 hours).

If updating via Homebrew instead, quit OneLeaf and run:

```bash
brew update
brew upgrade --cask --greedy funny-dog/tap/oneleaf
```

### ⌨️ Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌥ Space` (customizable) | Global show / hide main window |
| `Esc` | Hide window & restore previous app focus |
| `⌘ ↩` | Copy active item and hide window |
| `⌘ N` | New note |
| `⌘ ⇧ D` | New sketch |
| `⌘ K` / `⌥ ⌘ F` | Focus sidebar search |
| `⌘ V` (outside text input) | Create card from clipboard |
| `⌘ \` | Toggle inbox sidebar |
| `⌘ L` | Toggle Markdown checklist item |
| `⌘ [` / `⌘ ]` | Previous / next card |
| `⌘ ⌫` | Delete active card |
| `⌘ ,` | Open Settings |

> Global hotkeys use native Carbon `RegisterEventHotKey` and require no Accessibility permission.

### 📄 License

MIT License — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
