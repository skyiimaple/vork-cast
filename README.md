# Vorkcast

轻量、纯原生 macOS 开发者效率工作台（SwiftUI + AppKit，零第三方依赖，**常驻主窗口 + 快捷浮窗双模式**，目标待机内存 < 50 MB）。

![Vorkcast 架构图](./docs/architecture.svg)

## 设计原则

- **纯原生零依赖**：仅使用 macOS 系统框架（`SwiftUI`、`AppKit`、`Carbon`、`CryptoKit`、`ApplicationServices`、`ServiceManagement`、`UniformTypeIdentifiers`、`sqlite3`），无 Electron / Node / 内置 WebView 常驻开销。
- **常驻主窗口 + 快捷浮窗双模式（支持一键切换轻量模式）**：完整双模式下，打开主窗口时在 Dock 与菜单栏显示完整工作台（内嵌设置页面，点外部不消失）；关闭主窗口（`✕` / `⌘W` / `⌘Q` / Dock 退出）时自动隐藏主窗口与 Dock 图标，仅保留顶部状态栏图标、快捷浮窗与后台监听；开启**轻量模式**（可在状态栏菜单、设置 → 通用或浮窗命令中切换）后，启动静默常驻状态栏并释放主窗口内存，主快捷键（默认 `⌥ Space`）直接呼出快捷浮窗，设置页也在浮窗内打开，且依然支持在设置中自定义各模块在常驻主窗口或快捷浮窗的展示。
- **数据本地优先**：剪贴板元信息存本地 SQLite，图片原图落盘；Notes 直接以纯 Markdown 文件存储，可自由接入 iCloud Drive / Git / Obsidian。

## 里程碑规划与功能清单

| 阶段 | 状态 | 内容 |
| :--- | :--- | :--- |
| **M1** | 已完成 | 原生悬浮面板骨架、全局热键（默认 `⌥ Space`）、MenuBar 托盘、内嵌设置页与权限自检、菜单展示自定义、粘贴板历史（分栏预览 + 图片落盘 + 来源 App 元信息 + 直贴）、Notes 本地 Markdown 快速笔记 |
| **M2** | 已完成 | **快速启动器**（扫描目录 `package.json`，自动识别 `pnpm/yarn/bun/npm`、内联或终端运行脚本）、**当前应用快捷键查看**（`AXUIElement` + 自定义 JSON 补充表） |
| **M3** | 已完成 | **文件清理**（Xcode/Homebrew/npm/pnpm/bun/pip/uv/Cargo/Go 缓存、日志、Downloads 大安装包与自定义目录）、**深度 App 卸载与孤儿残留检查**（含进程、`LaunchDaemons`/`LaunchAgents`、`PrivilegedHelperTools`、Library 缓存与按需提权清理） |
| **M4** | 已完成 | **Hermes & Pi 智能体**（本地 CLI 与 OpenAI 兼容 HTTP SSE 流式对话、健康检测、工作目录上下文、文件清理/卸载结果一键交由 Agent 审核） |
| **Future** | 预留扩展 | Notes 可选网页嵌套（懒加载 `WKWebView` + 闲置自动回收） |

## 默认快捷键

- **显示 / 隐藏主窗口**：`⌥ Space`（可在设置中录制自定义）
- **快捷浮窗：快速启动器**：`⌥⌘ P`（可在 `通用` 或 `快速启动器` 设置中录制自定义/开关）
- **快捷浮窗：粘贴板历史**：`⌥⌘ V`（可在 `通用` 或 `粘贴板` 设置中录制自定义/开关）
- **快捷浮窗：当前应用快捷键**：`⌥⌘ K`（可在设置中录制自定义）
- **打开内嵌设置页**：`⌘ ,`
- **关闭 / 隐藏常驻主窗口（保持浮窗与后台监听运行）**：`⌘ W` 或 `⌘ Q`
- **彻底退出 Vorkcast**：`⌥⌘ Q` 或顶部状态栏菜单「彻底退出 Vorkcast」

## 工程结构

```text
vork-cast/
├── Package.swift
├── Resources/
│   └── Info.plist
├── scripts/
│   └── bundle.sh
├── Sources/
│   ├── VorkcastCore/
│   │   ├── Core/
│   │   │   ├── AppPaths.swift
│   │   │   ├── ExecutableResolver.swift
│   │   │   ├── HotkeyDescriptor.swift
│   │   │   ├── PermissionChecker.swift
│   │   │   ├── SQLiteDatabase.swift
│   │   │   └── SettingsStore.swift
│   │   └── Modules/
│   │       ├── Agents/
│   │       ├── AppUninstaller/
│   │       ├── Clipboard/
│   │       ├── FileCleaner/
│   │       ├── Notes/
│   │       ├── ProjectLauncher/
│   │       └── ShortcutViewer/
│   └── Vorkcast/
│       ├── App/
│       └── UI/
└── Tests/
    └── VorkcastCoreTests/
```

## 构建、测试与打包

要求：macOS 14+，Swift 6.0+（仅 Command Line Tools 即可构建，无需完整 Xcode）。

```bash
# 编译
swift build

# 运行单元测试（Swift Testing）
swift test

# 一次性配置本地签名证书（推荐：避免每次重新打包后辅助功能/磁盘权限失效）
./scripts/setup-signing.sh

# 打包为可双击运行的 .app
./scripts/bundle.sh

# 启动应用
open dist/Vorkcast.app
```

## 系统权限说明

- **辅助功能（Accessibility）**：用于剪贴板选中条目后自动发送 `⌘V` 粘贴回原应用，以及 `App Shortcuts Viewer` 读取当前应用菜单栏快捷键。
- **完全磁盘访问权限（Full Disk Access）**：用于 `File Cleaner` 和 `App Uninstaller` 访问系统缓存与受保护目录。可在常驻窗口设置页（`⌘,`）的权限自检面板中查看状态并一键跳转授权。
