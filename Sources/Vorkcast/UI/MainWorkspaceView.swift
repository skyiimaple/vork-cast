import SwiftUI
import VorkcastCore

struct MainWorkspaceView: View {
    @ObservedObject var state: MainWorkspaceState
    @ObservedObject var router: AppRouter
    @ObservedObject var container: AppContainer
    @ObservedObject var settings: SettingsStore
    let onHideMainWindow: () -> Void

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 245)
        } detail: {
            detailArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebar: some View {
        let efficiencyModules: [VorkcastModule] = [.clipboard, .notes].filter { settings.isVisibleInMainWindow($0) }
        let devModules: [VorkcastModule] = [.launcher, .shortcuts].filter { settings.isVisibleInMainWindow($0) }
        let agentModules: [VorkcastModule] = [.agents].filter { settings.isVisibleInMainWindow($0) }
        let maintenanceModules: [VorkcastModule] = [.cleaner, .uninstaller].filter { settings.isVisibleInMainWindow($0) }

        return List(selection: Binding<MainSection?>(
            get: { state.selectedSection == .settings ? nil : state.selectedSection },
            set: { newValue in
                if let newValue {
                    state.selectedSection = newValue
                }
            }
        )) {
            if !efficiencyModules.isEmpty {
                Section("效率工具") {
                    ForEach(efficiencyModules) { module in
                        sidebarRow(MainSection.from(module: module), hotkeyBadge: hotkeyBadge(for: module))
                    }
                }
            }

            if !devModules.isEmpty {
                Section("开发提效") {
                    ForEach(devModules) { module in
                        sidebarRow(MainSection.from(module: module), hotkeyBadge: hotkeyBadge(for: module))
                    }
                }
            }

            if !agentModules.isEmpty {
                Section("AI 智能体") {
                    ForEach(agentModules) { module in
                        sidebarRow(MainSection.from(module: module), hotkeyBadge: hotkeyBadge(for: module))
                    }
                }
            }

            if !maintenanceModules.isEmpty {
                Section("系统维护") {
                    ForEach(maintenanceModules) { module in
                        sidebarRow(MainSection.from(module: module), hotkeyBadge: hotkeyBadge(for: module))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                Button {
                    state.selectedSection = .settings
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(state.selectedSection == .settings ? Color.accentColor : Color.secondary)
                        Text("Vorkcast 设置")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(state.selectedSection == .settings ? Color.accentColor : Color.primary)
                        Spacer()
                        Text("⌘ ,")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(state.selectedSection == .settings ? Color.accentColor.opacity(0.12) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .background(.bar)
        }
    }

    private func hotkeyBadge(for module: VorkcastModule) -> String? {
        switch module {
        case .clipboard:
            return settings.clipboardHotkeyEnabled ? settings.clipboardHotkey.displayString : nil
        case .launcher:
            return settings.launcherHotkeyEnabled ? settings.launcherHotkey.displayString : nil
        case .shortcuts:
            return settings.shortcutsHotkey.displayString
        case .notes, .agents, .cleaner, .uninstaller:
            return nil
        }
    }

    private func sidebarRow(_ section: MainSection, hotkeyBadge: String?) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5)
                .fill(section.accentColor.opacity(0.16))
                .frame(width: 22, height: 22)
                .overlay(
                    Image(systemName: section.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(section.accentColor)
                )

            Text(section.rawValue)
                .font(.system(size: 13))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let hotkeyBadge {
                Text(hotkeyBadge)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
        }
        .tag(section)
    }

    private var detailArea: some View {
        ZStack(alignment: .top) {
            Group {
                switch state.selectedSection {
                case .clipboard:
                    ClipboardHistoryView(
                        router: router,
                        store: container.clipboardStore,
                        monitor: container.clipboardMonitor,
                        isInFloatingPanel: false,
                        onBack: {},
                        onDismiss: onHideMainWindow
                    )
                case .notes:
                    NotesView(
                        router: router,
                        notesStore: container.notesStore,
                        isInFloatingPanel: false,
                        onBack: {},
                        onDismiss: onHideMainWindow,
                        onPreviewFile: { url in
                            container.fileViewerManager.openFiles([url])
                        }
                    )
                case .launcher:
                    ProjectLauncherView(
                        router: router,
                        settings: settings,
                        scriptRunner: container.scriptRunner,
                        isInFloatingPanel: false,
                        onBack: {}
                    )
                case .shortcuts:
                    ShortcutViewerView(
                        router: router,
                        settings: settings,
                        customShortcutsDirectory: container.paths.shortcutsDirectory,
                        isInFloatingPanel: false,
                        onBack: {},
                        onDismiss: {}
                    )
                case .agents:
                    AgentChatView(
                        router: router,
                        settings: settings,
                        store: container.agentStore,
                        isInFloatingPanel: false,
                        onBack: {},
                        onOpenAgentSettings: {
                            state.selectedSettingsTab = .agents
                            state.selectedSection = .settings
                        }
                    )
                case .cleaner:
                    FileCleanerView(
                        router: router,
                        settings: settings,
                        isInFloatingPanel: false,
                        onBack: {},
                        onAskAgent: { prompt in
                            container.agentStore.startReview(prompt: prompt)
                            state.selectedSection = .agents
                        }
                    )
                case .uninstaller:
                    AppUninstallerView(
                        router: router,
                        settings: settings,
                        isInFloatingPanel: false,
                        onBack: {},
                        onAskAgent: { prompt in
                            container.agentStore.startReview(prompt: prompt)
                            state.selectedSection = .agents
                        }
                    )
                case .settings:
                    SettingsView(
                        settings: settings,
                        clipboardStore: container.clipboardStore,
                        clipboardMonitor: container.clipboardMonitor,
                        agentStore: container.agentStore,
                        selectedTab: $state.selectedSettingsTab
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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
    }
}
