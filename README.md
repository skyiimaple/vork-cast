<div align="center">

# Vorkcast

轻量、纯原生 macOS 开发者效率工作台 · SwiftUI + AppKit 零第三方依赖

[核心特性](#核心特性) · [快速上手](#快速上手) · [功能模块与结构](#功能模块与工程结构)

<br />

<img alt="Vorkcast 架构图" src="./docs/architecture.svg" width="100%" />

<sub>常驻主窗口 + 快捷浮窗双模式 · 一键轻量模式 · 目标待机内存 &lt; 50 MB</sub>

</div>

<br />

## 核心特性

- **纯原生零依赖**：仅使用 macOS 系统框架（`SwiftUI`、`AppKit`、`Carbon`、`CryptoKit`、`ApplicationServices`、`ServiceManagement`、`UniformTypeIdentifiers`、`sqlite3`），无 Electron / Node / 常驻 WebView 开销。
- **双模式与一键轻量模式**：完整模式提供主窗口与工作台，关闭主窗口后自动收起仅保留菜单栏托盘；开启轻量模式后静默驻留状态栏释放内存，`⌥ Space` 直接呼出快捷浮窗。
- **数据本地优先**：剪贴板元信息存入本地 SQLite、图片原图落盘；Notes 以纯 Markdown 文件存储，可无缝接入 iCloud Drive、Git 或 Obsidian。
- **开发者效率与 Agent 协同**：集成剪贴板历史、Markdown Notes、项目脚本快速启动器、当前应用快捷键查看、开发缓存清理与深度卸载，以及 Hermes & Pi 智能体流式对话。

## 快速上手

```bash
swift build
swift test
swift run
```

> 运行要求：macOS 与 Xcode / Swift 工具链。首次使用全局热键、当前应用快捷键读取或剪贴板直贴时，按应用内「权限自检」引导授予辅助功能（Accessibility）权限即可。

## 功能模块与工程结构

<details>
<summary>查看全部 7 大功能模块与目录结构</summary>

<br />

| 模块 | 状态 | 能力说明 |
| --- | --- | --- |
| 悬浮面板与系统托盘 | 已完成 | 全局热键（默认 `⌥ Space`）、MenuBar 托盘、内嵌设置页、权限自检与模块显隐自定义 |
| 剪贴板历史 | 已完成 | 分栏预览、图片落盘、来源 App 元信息记录与一键直贴 |
| 本地 Markdown Notes | 已完成 | 纯本地 Markdown 快速笔记与目录同步 |
| 快速启动器 | 已完成 | 扫描目录 `package.json`，自动识别 `pnpm/yarn/bun/npm` 并内联或终端运行脚本 |
| 当前应用快捷键查看 | 已完成 | 基于 `AXUIElement` 读取当前应用菜单快捷键，支持自定义 JSON 补充表 |
| 文件清理与深度卸载 | 已完成 | 清理 Xcode/Homebrew/npm/pnpm/pip/Cargo/Go 缓存及大安装包；检测 App 进程、LaunchAgents/Daemons 与残留文件并支持按需提权清理 |
| Hermes & Pi 智能体 | 已完成 | 支持本地 CLI 与 OpenAI 兼容 HTTP SSE 流式对话、健康检测、工作目录上下文，以及将清理/卸载结果一键交由 Agent 审核 |

```text
vork-cast/
├── Package.swift     # Swift Package 工程定义
├── Sources/          # SwiftUI / AppKit 应用源码与各效率模块
├── Resources/        # 应用图标与本地资源
├── Tests/            # 单元测试
├── docs/             # 架构图与设计文档
└── scripts/          # 本地打包与辅助脚本
```

</details>
