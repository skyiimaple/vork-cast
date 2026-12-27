import AppKit
import SwiftUI
import VorkcastCore

private struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let keywords: String
    let category: String
    let iconName: String
    let iconColor: Color
    let shortcutHint: String?
    let action: () -> Void
}

struct CommandPaletteView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var container: AppContainer
    let onDismiss: () -> Void
    let onOpenMainWindow: () -> Void
    let onOpenSettings: (SettingsTab) -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch router.route {
                case .root:
                    RootLauncherView(
                        router: router,
                        container: container,
                        settings: container.settings,
                        onDismiss: onDismiss,
                        onOpenMainWindow: onOpenMainWindow,
                        onOpenSettings: { onOpenSettings(.general) }
                    )
                case .clipboard:
                    ClipboardHistoryView(
                        router: router,
                        store: container.clipboardStore,
                        monitor: container.clipboardMonitor,
                        onBack: { router.route = .root },
                        onDismiss: onDismiss
                    )
                case .notes:
                    NotesView(
                        router: router,
                        notesStore: container.notesStore,
                        onBack: { router.route = .root },
                        onDismiss: onDismiss,
                        onPreviewFile: { url in
                            container.fileViewerManager.openFiles([url])
                        }
                    )
                case .launcher:
                    ProjectLauncherView(
                        router: router,
                        settings: container.settings,
                        scriptRunner: container.scriptRunner,
                        onBack: { router.route = .root }
                    )
                case .shortcuts:
                    ShortcutViewerView(
                        router: router,
                        settings: container.settings,
                        customShortcutsDirectory: container.paths.shortcutsDirectory,
                        onBack: { router.route = .root },
                        onDismiss: onDismiss
                    )
                case .agents:
                    AgentChatView(
                        router: router,
                        settings: container.settings,
                        store: container.agentStore,
                        onBack: { router.route = .root },
                        onOpenAgentSettings: { onOpenSettings(.agents) }
                    )
                case .cleaner:
                    FileCleanerView(
                        router: router,
                        settings: container.settings,
                        onBack: { router.route = .root },
                        onAskAgent: { prompt in
                            container.agentStore.startReview(prompt: prompt)
                            router.route = .agents
                        }
                    )
                case .uninstaller:
                    AppUninstallerView(
                        router: router,
                        settings: container.settings,
                        onBack: { router.route = .root },
                        onAskAgent: { prompt in
                            container.agentStore.startReview(prompt: prompt)
                            router.route = .agents
                        }
                    )
                case .settings:
                    SettingsView(
                        settings: container.settings,
                        clipboardStore: container.clipboardStore,
                        clipboardMonitor: container.clipboardMonitor,
                        agentStore: container.agentStore,
                        selectedTab: $router.selectedSettingsTab,
                        isInFloatingPanel: true,
                        onBack: { router.route = .root }
                    )
                }
            }

            if let toast = router.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(10)
            }
        }
        .animation(.easeOut(duration: 0.14), value: router.toastMessage)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RootLauncherView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var container: AppContainer
    @ObservedObject var settings: SettingsStore
    let onDismiss: () -> Void
    let onOpenMainWindow: () -> Void
    let onOpenSettings: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var selectedCommandID: String? = "clipboard"
    @State private var clipboardCount: Int = 0
    @State private var notesCount: Int = 0
    @State private var suppressScrollAnimation: Bool = false
    @State private var keyMonitor: Any?

    private var commands: [PaletteCommand] {
        var all: [PaletteCommand] = []

        if settings.isVisibleInFloatingPanel(.clipboard) {
            all.append(PaletteCommand(
                id: "clipboard",
                title: "粘贴板历史",
                subtitle: "已保存 \(clipboardCount) 条记录 · 支持文本、图片、链接与文件",
                keywords: "clipboard history paste 剪贴板 粘贴板",
                category: "效率工具",
                iconName: "doc.on.clipboard.fill",
                iconColor: .red,
                shortcutHint: settings.clipboardHotkeyEnabled ? settings.clipboardHotkey.displayString : nil,
                action: { router.route = .clipboard }
            ))
        }

        if settings.isVisibleInFloatingPanel(.notes) {
            all.append(PaletteCommand(
                id: "notes",
                title: "快速笔记",
                subtitle: "本地文件夹共 \(notesCount) 篇 Markdown 笔记",
                keywords: "notes markdown 笔记 便签",
                category: "效率工具",
                iconName: "note.text",
                iconColor: .orange,
                shortcutHint: nil,
                action: { router.route = .notes }
            ))
        }

        if settings.isVisibleInFloatingPanel(.launcher) {
            all.append(PaletteCommand(
                id: "launcher",
                title: "快速启动器",
                subtitle: "已配置 \(settings.launcherScanPaths.count) 个扫描目录 · 扫描 package.json 并运行脚本",
                keywords: "launcher package.json npm pnpm yarn bun scripts 项目 启动器 快速启动器",
                category: "开发提效",
                iconName: "shippingbox.fill",
                iconColor: .blue,
                shortcutHint: settings.launcherHotkeyEnabled ? settings.launcherHotkey.displayString : nil,
                action: { router.route = .launcher }
            ))
        }

        if settings.isVisibleInFloatingPanel(.shortcuts) {
            all.append(PaletteCommand(
                id: "shortcuts",
                title: "当前应用快捷键",
                subtitle: router.previousAppName.map { "查看「\($0)」当前支持的快捷键" } ?? "查看当前前台应用支持的快捷键",
                keywords: "shortcuts keymap keybindings 快捷键",
                category: "开发提效",
                iconName: "keyboard.fill",
                iconColor: .indigo,
                shortcutHint: settings.shortcutsHotkey.displayString,
                action: { router.route = .shortcuts }
            ))
        }

        if settings.isVisibleInFloatingPanel(.agents) {
            all.append(PaletteCommand(
                id: "agents",
                title: "Hermes & Pi 智能体",
                subtitle: "流式对话、代码与系统清理辅助审核（默认：\(settings.defaultAgent.displayName)）",
                keywords: "agent hermes pi ai chat 智能体 助手",
                category: "AI 智能体",
                iconName: "brain.head.profile",
                iconColor: .purple,
                shortcutHint: nil,
                action: { router.route = .agents }
            ))
        }

        if settings.isVisibleInFloatingPanel(.cleaner) {
            all.append(PaletteCommand(
                id: "cleaner",
                title: "文件清理",
                subtitle: "清理 Xcode、Homebrew、npm/pnpm/uv 缓存、日志与安装包",
                keywords: "cleaner cache logs 清理 缓存 垃圾",
                category: "系统维护",
                iconName: "sparkles.rectangle.stack.fill",
                iconColor: .teal,
                shortcutHint: nil,
                action: { router.route = .cleaner }
            ))
        }

        if settings.isVisibleInFloatingPanel(.uninstaller) {
            all.append(PaletteCommand(
                id: "uninstaller",
                title: "应用卸载与残留检查",
                subtitle: "彻底卸载 App 并清理后台服务、LaunchDaemons 与残留缓存",
                keywords: "uninstall leftover orphan daemon 卸载 残留 清理",
                category: "系统维护",
                iconName: "trash.slash.fill",
                iconColor: .pink,
                shortcutHint: nil,
                action: { router.route = .uninstaller }
            ))
        }

        if !settings.lightweightMode {
            all.append(PaletteCommand(
                id: "main-window",
                title: "打开常驻主窗口",
                subtitle: "切换到完整侧边栏工作台（含所有已启用模块与设置）",
                keywords: "main window workspace 主窗口 常驻",
                category: "系统维护",
                iconName: "macwindow",
                iconColor: .accentColor,
                shortcutHint: settings.hotkey.displayString,
                action: onOpenMainWindow
            ))
        }

        all.append(PaletteCommand(
            id: "toggle-lightweight-mode",
            title: settings.lightweightMode ? "关闭轻量模式（恢复常驻主窗口）" : "切换为轻量模式（仅状态栏与浮窗）",
            subtitle: settings.lightweightMode ? "恢复完整双模式与侧边栏主窗口" : "释放常驻主窗口与 Dock 图标，仅保留状态栏与快捷浮窗",
            keywords: "lightweight mode compact 轻量 模式 状态栏 浮窗",
            category: "系统维护",
            iconName: settings.lightweightMode ? "macwindow" : "bolt.fill",
            iconColor: .mint,
            shortcutHint: nil,
            action: { settings.lightweightMode.toggle() }
        ))

        all.append(PaletteCommand(
            id: "settings",
            title: "Vorkcast 设置",
            subtitle: "快捷键、菜单展示、系统权限、粘贴板、笔记、启动器与智能体配置",
            keywords: "settings preferences config 设置 偏好 菜单",
            category: "系统维护",
            iconName: "gearshape.fill",
            iconColor: .gray,
            shortcutHint: "⌘ ,",
            action: onOpenSettings
        ))

        let q = router.rootQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.subtitle.localizedCaseInsensitiveContains(q)
                || $0.keywords.localizedCaseInsensitiveContains(q)
                || $0.category.localizedCaseInsensitiveContains(q)
        }
    }

    private var categorizedCommands: [(category: String, items: [PaletteCommand])] {
        let order = ["效率工具", "开发提效", "AI 智能体", "系统维护"]
        return order.compactMap { cat in
            let items = commands.filter { $0.category == cat }
            guard !items.isEmpty else { return nil }
            return (category: cat, items: items)
        }
    }

    private var orderedCommands: [PaletteCommand] {
        categorizedCommands.flatMap(\.items)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top search bar
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("搜索 Vorkcast 命令或模块…", text: $router.rootQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($isSearchFocused)

                if !router.rootQuery.isEmpty {
                    Button {
                        router.rootQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Text(container.settings.hotkey.displayString)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            ScrollViewReader { proxy in
                let topAnchorID = "palette-list-top"
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Color.clear
                            .frame(height: 0)
                            .id(topAnchorID)

                        ForEach(categorizedCommands, id: \.category) { group in
                            sectionHeader(group.category)
                            ForEach(group.items) { cmd in
                                commandRow(cmd)
                                    .id(cmd.id)
                            }
                        }

                        if commands.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 24))
                                    .foregroundStyle(.tertiary)
                                Text("没有匹配的命令")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .onAppear {
                    scrollInstantly(proxy, to: topAnchorID, anchor: .top)
                }
                .onChange(of: router.resetToken) { _, _ in
                    scrollInstantly(proxy, to: topAnchorID, anchor: .top)
                }
                .onChange(of: router.presentationToken) { _, _ in
                    scrollInstantly(proxy, to: topAnchorID, anchor: .top)
                }
                .onChange(of: selectedCommandID) { _, newID in
                    if let newID {
                        let shouldAnimate = !suppressScrollAnimation
                        suppressScrollAnimation = false
                        if newID == orderedCommands.first?.id {
                            scroll(proxy, to: topAnchorID, anchor: .top, animated: shouldAnimate)
                        } else {
                            scroll(proxy, to: newID, anchor: .center, animated: shouldAnimate)
                        }
                    }
                }
            }

            Divider()

            // Bottom bar
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.accentColor.opacity(0.18))
                        .frame(width: 20, height: 20)
                        .overlay(
                            Image(systemName: "command.square.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        )
                    Text("Vorkcast")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    triggerSelected()
                } label: {
                    HStack(spacing: 5) {
                        Text("打开")
                            .font(.system(size: 12, weight: .medium))
                        KeyCapView("↵")
                    }
                }
                .buttonStyle(.plain)

                Divider()
                    .frame(height: 14)

                Button {
                    onOpenSettings()
                } label: {
                    HStack(spacing: 4) {
                        Text("设置")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        KeyCapView("⌘")
                        KeyCapView(",")
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .onAppear {
            refreshCounts()
            isSearchFocused = true
            suppressScrollAnimation = true
            selectedCommandID = orderedCommands.first?.id
            DispatchQueue.main.async { suppressScrollAnimation = false }
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: router.resetToken) { _, _ in
            suppressScrollAnimation = true
            selectedCommandID = orderedCommands.first?.id
            DispatchQueue.main.async { suppressScrollAnimation = false }
        }
        .onChange(of: router.presentationToken) { _, _ in
            refreshCounts()
            suppressScrollAnimation = true
            selectedCommandID = orderedCommands.first?.id
            DispatchQueue.main.async { suppressScrollAnimation = false }
            isSearchFocused = true
        }
        .onChange(of: router.rootQuery) { _, _ in
            ensureValidSelection()
        }
    }

    private func scrollInstantly<ID: Hashable>(_ proxy: ScrollViewProxy, to id: ID, anchor: UnitPoint) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    private func scroll<ID: Hashable>(_ proxy: ScrollViewProxy, to id: ID, anchor: UnitPoint, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.1)) {
                proxy.scrollTo(id, anchor: anchor)
            }
        } else {
            scrollInstantly(proxy, to: id, anchor: anchor)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 5)
            .padding(.bottom, 2)
    }

    private func commandRow(_ cmd: PaletteCommand) -> some View {
        let isSelected = selectedCommandID == cmd.id
        return Button {
            selectedCommandID = cmd.id
            cmd.action()
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(cmd.iconColor.opacity(0.16))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: cmd.iconName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(cmd.iconColor)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(cmd.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(cmd.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let hint = cmd.shortcutHint {
                    Text(hint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text("命令")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.primary.opacity(0.10) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func refreshCounts() {
        clipboardCount = (try? container.clipboardStore.fetch(limit: 500).count) ?? 0
        notesCount = container.notesStore.loadAll().count
    }

    private func ensureValidSelection() {
        let currentList = orderedCommands
        guard !currentList.isEmpty else {
            selectedCommandID = nil
            return
        }
        if let selectedCommandID, currentList.contains(where: { $0.id == selectedCommandID }) {
            return
        }
        selectedCommandID = currentList.first?.id
    }

    private func moveSelection(_ delta: Int) {
        let list = orderedCommands
        guard !list.isEmpty else { return }
        guard let currentID = selectedCommandID,
              let idx = list.firstIndex(where: { $0.id == currentID }) else {
            selectedCommandID = list.first?.id
            return
        }
        let next = max(0, min(list.count - 1, idx + delta))
        selectedCommandID = list[next].id
    }

    private func triggerSelected() {
        guard let id = selectedCommandID,
              let cmd = orderedCommands.first(where: { $0.id == id }) else { return }
        cmd.action()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(true) else { return event }
            guard router.route == .root else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            if mods.contains(.command), event.charactersIgnoringModifiers == "," {
                onOpenSettings()
                return nil
            }

            switch Int(event.keyCode) {
            case 125: // Down arrow
                moveSelection(1)
                return nil
            case 126: // Up arrow
                moveSelection(-1)
                return nil
            case 36, 76: // Return / Enter
                triggerSelected()
                return nil
            case 53: // Escape
                onDismiss()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

struct KeyCapView: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
    }
}
