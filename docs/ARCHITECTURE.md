# OneLeaf 架构与开发说明

## 模块分层

OneLeaf 采用简洁的双目标 Swift Package 架构，将无 UI 依赖的核心业务层与 macOS 原生界面层清晰分离：

1. **`OneLeafCore`（核心逻辑与存储层，完整单元测试覆盖）**
   - `Models/`：`LeafItem`、`SketchDocument` / `SketchElement`、`AppSettings`、`WorkspaceState`。
   - `Storage/`：
     - `LeafStorageLayout`：管理 `~/Library/Application Support/OneLeaf/` 目录结构、受管副本可用性检查与大小计算，并通过 `isPathStrictlyInsideManagedStorage(_:)` 强制执行路径边界保护，确保删除逻辑绝不越界触碰外部文件。
     - `LeafRepository`：原子化 `manifest.json` 读写、空草稿复用与清理、关键词搜索与按更新时间排序、文件与文件夹的受管副本导入。
   - `Logic/`：
     - `MarkdownAssist`：纯文本标题/摘要提取、列表与任务清单回车续写、清单项状态切换。
     - `SketchRenderer`：纯 Core Graphics 矢量渲染（支持二次贝塞尔平滑笔迹、箭头、矩形、中英文文字），自动裁剪边距输出 2x 高清 PNG。
     - `ExportEngine`：安全文件名清洗、防覆盖自动编号（`Name (2).ext`）、拖出到访达所用的各类型单卡复制。
     - `NoteSaveScheduler`：防抖保存调度与失败保留重试。
   - `Update/`：
     - `VersionComparator`：语义化版本号比较。
     - `UpdatePolicy`：GitHub Releases 响应解析、固定版本资产白名单校验、缓存策略与下载超时状态机（`DownloadTimeoutTracker`）。
     - `UpdateIntegrity` & `CodeSignatureCheck`：SHA-256 严格解析、流式 `CryptoKit.SHA256` 计算，以及基于 Security 框架的同证书验签策略。
     - `UpdatePackageCheck`：安装前核对 Bundle ID、预期版本、严格递增与最低系统版本要求。
     - `UpdateInstallReceipt`：新版启动完成初始化后的回执核对与 `OneLeaf.old.app` 备份安全清理。
   - `Localization/L10n.swift`：跟随系统的简体中文与英文双语支持。

2. **`OneLeafApp`（macOS 原生界面与系统集成层）**
   - `App/`：`OneLeafAppMain`（`LSUIElement` 菜单栏应用入口、启动参数路由与更新回执确认）、`AppCoordinator`（菜单栏、浮动主面板、偏好设置窗与焦点恢复协调）、`AppState`（`@MainActor` 响应式状态容器）。
   - `System/`：
     - `GlobalHotkeyManager`：基于 Carbon `RegisterEventHotKey` 的全局唤起热键管理，无需辅助功能权限。
     - `PasteboardService`：拖入内容解析与纯文本/PNG/文件 URL 复制（无后台监听）。
     - `DragOutHelper`：基于 AppKit `NSDraggingSource`（严格 `.copy` 语义）的拖出引擎，兼顾访达、浏览器、聊天软件与编辑器。
     - `UpdateChecker` & `UpdateDownloadDelegate`：应用内手动/定时自动检查、流式下载、校验、提交待保存编辑及带自动回滚机制的安全替换重启。
   - `Windows/`：`FloatingPanel`。
   - `Views/`：`MainWorkspaceView`、`InboxSidebarView`、`NoteEditorView`、`SketchCanvasView`、`CardDetailView`、`SettingsView`、`DragSourceOverlayView`、`DesignSystem`、`AppleChrome`。

## 数据目录结构

```text
~/Library/Application Support/OneLeaf/
├── manifest.json         # 元数据、配置、工作区状态（原子写入）
├── Notes/<uuid>.txt      # 纯文本笔记内容（UTF-8）
├── Sketches/<uuid>.json  # 可编辑画板对象模型
├── Assets/<uuid>.png     # 粘贴或拖入的托管图片
├── Files/<uuid>/...      # 拖入的托管文件与文件夹副本
├── update-pending.plist  # 自动更新待确认回执（新版确认启动后自动清理）
└── last-update-error.txt # 上次更新失败原因（启动提示后自动清理）
```

## 构建与发版脚本

- `scripts/setup-signing.sh`：生成并导入 `"OneLeaf Self-Signed"` 代码签名证书。
- `scripts/ci.sh`：本地与 GitHub Actions 共用的完整 CI（单元测试、Release 构建、Plist/Entitlements 与脚本语法校验）。
- `scripts/build.sh`：构建 arm64 Release、Hardened Runtime 签名、生成确定性 DMG 布局并打包 DMG / ZIP / `.sha256`。
- `scripts/install-local.sh`：本地安装到 `/Applications/OneLeaf.app` 并严格验签。
- `scripts/sync-homebrew-cask.sh`：同步更新 `funny-dog/tap/oneleaf` 并校验 `brew style` / `audit` / `fetch`。
- `scripts/release.sh`：一键自动化发版流水线（校验 → 本地准备 → 原子推送 → 等待远端 CI → 核验后发布 Release → 同步 Homebrew Cask）。
