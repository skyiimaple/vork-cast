import AppKit
import SwiftUI
import VorkcastCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case modules = "菜单展示"
    case clipboard = "粘贴板"
    case notes = "快速笔记"
    case launcher = "快速启动器"
    case cleaner = "文件清理"
    case agents = "智能体"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .modules: return "sidebar.left"
        case .clipboard: return "doc.on.clipboard"
        case .notes: return "note.text"
        case .launcher: return "shippingbox"
        case .cleaner: return "sparkles.rectangle.stack"
        case .agents: return "brain.head.profile"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    let clipboardStore: ClipboardStore
    let clipboardMonitor: ClipboardMonitor
    @ObservedObject var agentStore: AgentSessionStore
    @Binding var selectedTab: SettingsTab
    var isInFloatingPanel: Bool = false
    var onBack: (() -> Void)? = nil

    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            topTabBar
            Divider()

            Group {
                switch selectedTab {
                case .general:
                    GeneralSettingsTab(settings: settings)
                case .modules:
                    ModulesSettingsTab(settings: settings)
                case .clipboard:
                    ClipboardSettingsTab(
                        settings: settings,
                        clipboardStore: clipboardStore,
                        clipboardMonitor: clipboardMonitor
                    )
                case .notes:
                    NotesSettingsTab(settings: settings)
                case .launcher:
                    LauncherSettingsTab(settings: settings)
                case .cleaner:
                    CleanerSettingsTab(settings: settings)
                case .agents:
                    AgentsSettingsTab(settings: settings, agentStore: agentStore)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if isInFloatingPanel {
                installEscapeMonitor()
            }
        }
        .onDisappear {
            removeEscapeMonitor()
        }
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isInFloatingPanel, event.targetsFloatingPanel(true) else { return event }
            if Int(event.keyCode) == 53 {
                onBack?()
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private var topTabBar: some View {
        HStack(spacing: 12) {
            if isInFloatingPanel {
                Button {
                    onBack?()
                } label: {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Image(systemName: "arrow.left")
                                .font(.system(size: 11, weight: .semibold))
                        )
                }
                .buttonStyle(.plain)
                .help("返回主菜单 (Esc)")
            }

            Text("Vorkcast 设置")
                .font(.system(size: 14, weight: .semibold))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(SettingsTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button {
                            selectedTab = tab
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.symbolName)
                                    .font(.system(size: 11, weight: .medium))
                                Text(tab.rawValue)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - General Tab

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    @State private var permissionStatus = PermissionChecker.currentStatus()
    @State private var recordingTarget: HotkeyTarget?
    @State private var recorderMonitor: Any?

    private enum HotkeyTarget {
        case main
        case launcher
        case clipboard
        case shortcuts
    }

    var body: some View {
        Form {
            Section("运行模式") {
                Toggle("轻量模式（仅状态栏与快捷浮窗）", isOn: $settings.lightweightMode)
                Text("开启后释放常驻主窗口并隐藏 Dock 图标，主快捷键改为直接呼出快捷浮窗，降低待机内存；关闭后恢复常驻主窗口与双模式。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Section("全局快捷键与启动") {
                HStack {
                    Text(settings.lightweightMode ? "显示 / 隐藏快捷浮窗" : "显示 / 隐藏主窗口")
                    Spacer()
                    Text(settings.hotkey.displayString)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                    Button(recordingTarget == .main ? "请按下快捷键…" : "录制") {
                        toggleRecorder(for: .main)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Picker("主窗口预设", selection: $settings.hotkey) {
                    ForEach(HotkeyDescriptor.presets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                    if !HotkeyDescriptor.presets.contains(where: { $0.descriptor == settings.hotkey }) {
                        Text("自定义 (\(settings.hotkey.displayString))").tag(settings.hotkey)
                    }
                }

                HStack {
                    Text("快捷浮窗：粘贴板历史")
                    Spacer()
                    Text(settings.clipboardHotkey.displayString)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                    Button(recordingTarget == .clipboard ? "请按下快捷键…" : "录制") {
                        toggleRecorder(for: .clipboard)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Picker("粘贴板预设", selection: $settings.clipboardHotkey) {
                    ForEach(HotkeyDescriptor.clipboardPresets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                    if !HotkeyDescriptor.clipboardPresets.contains(where: { $0.descriptor == settings.clipboardHotkey }) {
                        Text("自定义 (\(settings.clipboardHotkey.displayString))").tag(settings.clipboardHotkey)
                    }
                }

                HStack {
                    Text("快捷浮窗：当前应用快捷键")
                    Spacer()
                    Text(settings.shortcutsHotkey.displayString)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                    Button(recordingTarget == .shortcuts ? "请按下快捷键…" : "录制") {
                        toggleRecorder(for: .shortcuts)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Picker("快捷键查看预设", selection: $settings.shortcutsHotkey) {
                    ForEach(HotkeyDescriptor.shortcutsPresets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                    if !HotkeyDescriptor.shortcutsPresets.contains(where: { $0.descriptor == settings.shortcutsHotkey }) {
                        Text("自定义 (\(settings.shortcutsHotkey.displayString))").tag(settings.shortcutsHotkey)
                    }
                }

                HStack {
                    Text("快捷浮窗：快速启动器")
                    Spacer()
                    Text(settings.launcherHotkey.displayString)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                    Button(recordingTarget == .launcher ? "请按下快捷键…" : "录制") {
                        toggleRecorder(for: .launcher)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Picker("快速启动器预设", selection: $settings.launcherHotkey) {
                    ForEach(HotkeyDescriptor.launcherPresets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                    if !HotkeyDescriptor.launcherPresets.contains(where: { $0.descriptor == settings.launcherHotkey }) {
                        Text("自定义 (\(settings.launcherHotkey.displayString))").tag(settings.launcherHotkey)
                    }
                }

                Toggle("开机自动启动", isOn: $settings.launchAtLogin)

                Picker("界面外观", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("macOS 系统权限自检") {
                permissionRow(
                    title: "辅助功能 (Accessibility)",
                    description: "用于粘贴板选中后自动粘贴 (⌘V)，以及读取当前应用快捷键。",
                    granted: permissionStatus.accessibilityGranted,
                    actionTitle: "打开辅助功能",
                    action: {
                        _ = PermissionChecker.checkAccessibility(prompt: true)
                        PermissionChecker.openAccessibilitySettings()
                    }
                )

                permissionRow(
                    title: "完全磁盘访问 (Full Disk Access)",
                    description: "用于文件清理与深度卸载残留检查访问受保护目录。",
                    granted: permissionStatus.fullDiskAccessGranted,
                    actionTitle: "打开磁盘访问",
                    action: {
                        PermissionChecker.openFullDiskAccessSettings()
                    }
                )

                HStack {
                    Spacer()
                    Button("刷新权限状态") {
                        permissionStatus = PermissionChecker.currentStatus()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            permissionStatus = PermissionChecker.currentStatus()
        }
        .onDisappear {
            stopRecorder()
        }
    }

    private func permissionRow(
        title: String,
        description: String,
        granted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                    Text(granted ? "已授权" : "未授权")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(granted ? Color.green : Color.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((granted ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                }
                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(actionTitle, action: action)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func toggleRecorder(for target: HotkeyTarget) {
        if recordingTarget == target {
            stopRecorder()
            return
        }
        stopRecorder()
        recordingTarget = target
        recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == 53 { // Escape cancels recording
                stopRecorder()
                return nil
            }
            if let descriptor = HotkeyDescriptor.from(event: event) {
                switch target {
                case .main:
                    settings.hotkey = descriptor
                case .launcher:
                    settings.launcherHotkey = descriptor
                case .clipboard:
                    settings.clipboardHotkey = descriptor
                case .shortcuts:
                    settings.shortcutsHotkey = descriptor
                }
                stopRecorder()
                return nil
            }
            return nil
        }
    }

    private func stopRecorder() {
        recordingTarget = nil
        if let recorderMonitor {
            NSEvent.removeMonitor(recorderMonitor)
            self.recorderMonitor = nil
        }
    }
}

// MARK: - Clipboard Tab

private struct ClipboardSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    let clipboardStore: ClipboardStore
    let clipboardMonitor: ClipboardMonitor

    @State private var newBundleID: String = ""
    @State private var imageCacheBytes: Int64 = 0
    @State private var statusMessage: String?
    @State private var isRecordingHotkey = false
    @State private var recorderMonitor: Any?

    var body: some View {
        Form {
            Section("快捷键") {
                Toggle("启用全局粘贴板快捷键", isOn: $settings.clipboardHotkeyEnabled)

                HStack {
                    Text("快捷浮窗：粘贴板历史")
                    Spacer()
                    Text(settings.clipboardHotkey.displayString)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                    Button(isRecordingHotkey ? "请按下快捷键…" : "录制") {
                        toggleClipboardRecorder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!settings.clipboardHotkeyEnabled)
                }

                Picker("预设快捷键", selection: $settings.clipboardHotkey) {
                    ForEach(HotkeyDescriptor.clipboardPresets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                    if !HotkeyDescriptor.clipboardPresets.contains(where: { $0.descriptor == settings.clipboardHotkey }) {
                        Text("自定义 (\(settings.clipboardHotkey.displayString))").tag(settings.clipboardHotkey)
                    }
                }
                .disabled(!settings.clipboardHotkeyEnabled)
            }

            Section("监听与保留策略") {
                Toggle("开启粘贴板历史记录", isOn: $settings.clipboardEnabled)

                Picker("历史保留时长", selection: $settings.clipboardRetentionDays) {
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("365 天").tag(365)
                }

                Picker("未置顶条目上限", selection: $settings.clipboardMaxItems) {
                    Text("200 条").tag(200)
                    Text("500 条").tag(500)
                    Text("1,000 条").tag(1000)
                    Text("2,000 条").tag(2000)
                }
            }

            Section("忽略的应用 (Bundle ID)") {
                ForEach(settings.ignoredBundleIDs, id: \.self) { bundleID in
                    HStack {
                        Text(bundleID)
                            .font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Button {
                            settings.ignoredBundleIDs.removeAll { $0 == bundleID }
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    TextField("例如 com.example.passwordapp", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") {
                        let trimmed = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty, !settings.ignoredBundleIDs.contains(trimmed) {
                            settings.ignoredBundleIDs.append(trimmed)
                            newBundleID = ""
                        }
                    }
                    .disabled(newBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("本地存储") {
                HStack {
                    Text("磁盘图片缓存占用")
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: imageCacheBytes, countStyle: .file))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack {
                    Button("清空未置顶记录", role: .destructive) {
                        try? clipboardStore.clearUnpinned()
                        clipboardMonitor.notifyManualMutation()
                        refreshCacheSize()
                        statusMessage = "已清空未置顶粘贴板记录。"
                    }

                    Button("清空全部历史与图片", role: .destructive) {
                        try? clipboardStore.clearAll()
                        clipboardMonitor.notifyManualMutation()
                        refreshCacheSize()
                        statusMessage = "已清空全部粘贴板历史和图片文件。"
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshCacheSize()
        }
        .onDisappear {
            stopClipboardRecorder()
        }
    }

    private func toggleClipboardRecorder() {
        if isRecordingHotkey {
            stopClipboardRecorder()
            return
        }
        isRecordingHotkey = true
        recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == 53 {
                stopClipboardRecorder()
                return nil
            }
            if let descriptor = HotkeyDescriptor.from(event: event) {
                settings.clipboardHotkey = descriptor
                stopClipboardRecorder()
                return nil
            }
            return nil
        }
    }

    private func stopClipboardRecorder() {
        isRecordingHotkey = false
        if let recorderMonitor {
            NSEvent.removeMonitor(recorderMonitor)
            self.recorderMonitor = nil
        }
    }

    private func refreshCacheSize() {
        imageCacheBytes = clipboardStore.totalImageCacheBytes()
    }
}

// MARK: - Notes Tab

private struct NotesSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("本地 Markdown 笔记目录") {
                Text(settings.notesDirectoryPath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack {
                    Button("选择目录…") {
                        chooseNotesFolder()
                    }
                    Button("在访达中显示") {
                        NSWorkspace.shared.open(settings.notesDirectoryURL)
                    }
                    Button("恢复默认") {
                        settings.notesDirectoryPath = AppPaths.shared.defaultNotesDirectory.path
                    }
                }
            }

            Section("网页笔记嵌套（未来预留扩展）") {
                Toggle("启用网页笔记模式（后续版本开放）", isOn: $settings.notesWebEmbedEnabled)
                    .disabled(true)

                TextField("目标笔记网址（如 https://memos.example.com）", text: $settings.notesWebEmbedURL)
                    .disabled(true)

                Picker("闲置自动回收 WebView", selection: $settings.notesWebIdleUnloadMinutes) {
                    Text("隐藏窗口立即释放").tag(1)
                    Text("3 分钟后释放").tag(3)
                    Text("5 分钟后释放").tag(5)
                }
                .disabled(true)

                Text("预留扩展位：采用懒加载 WKWebView + 闲置自动销毁机制，避免常驻内存开销。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择笔记目录"
        if panel.runModal() == .OK, let url = panel.url {
            settings.notesDirectoryPath = url.path
        }
    }
}

// MARK: - Launcher Tab

private struct LauncherSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    private let editorOptions = ["Visual Studio Code", "Cursor", "Antigravity", "Zed", "Xcode", "Finder"]
    private let terminalOptions = ["Terminal", "iTerm"]

    @State private var isRecordingHotkey = false
    @State private var recorderMonitor: Any?

    var body: some View {
        Form {
            Section("快捷键") {
                Toggle("启用全局快速启动器快捷键", isOn: $settings.launcherHotkeyEnabled)

                HStack {
                    Text("快捷浮窗：快速启动器")
                    Spacer()
                    Text(settings.launcherHotkey.displayString)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                    Button(isRecordingHotkey ? "请按下快捷键…" : "录制") {
                        toggleLauncherRecorder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!settings.launcherHotkeyEnabled)
                }

                Picker("预设快捷键", selection: $settings.launcherHotkey) {
                    ForEach(HotkeyDescriptor.launcherPresets, id: \.descriptor) { preset in
                        Text(preset.label).tag(preset.descriptor)
                    }
                    if !HotkeyDescriptor.launcherPresets.contains(where: { $0.descriptor == settings.launcherHotkey }) {
                        Text("自定义 (\(settings.launcherHotkey.displayString))").tag(settings.launcherHotkey)
                    }
                }
                .disabled(!settings.launcherHotkeyEnabled)
            }

            Section("package.json 扫描目录") {
                if settings.launcherScanPaths.isEmpty {
                    Text("尚未配置扫描目录。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.launcherScanPaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                settings.launcherScanPaths.removeAll { $0 == path }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button("添加工作区目录…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = true
                    panel.prompt = "添加目录"
                    if panel.runModal() == .OK {
                        for url in panel.urls where !settings.launcherScanPaths.contains(url.path) {
                            settings.launcherScanPaths.append(url.path)
                        }
                    }
                }
            }

            Section("默认打开方式") {
                Picker("默认编辑器", selection: $settings.launcherEditorApp) {
                    ForEach(editorOptions, id: \.self) { editor in
                        Text(editor).tag(editor)
                    }
                }
                Picker("外部终端", selection: $settings.launcherTerminalApp) {
                    ForEach(terminalOptions, id: \.self) { term in
                        Text(term).tag(term)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear {
            stopLauncherRecorder()
        }
    }

    private func toggleLauncherRecorder() {
        if isRecordingHotkey {
            stopLauncherRecorder()
            return
        }
        isRecordingHotkey = true
        recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == 53 {
                stopLauncherRecorder()
                return nil
            }
            if let descriptor = HotkeyDescriptor.from(event: event) {
                settings.launcherHotkey = descriptor
                stopLauncherRecorder()
                return nil
            }
            return nil
        }
    }

    private func stopLauncherRecorder() {
        isRecordingHotkey = false
        if let recorderMonitor {
            NSEvent.removeMonitor(recorderMonitor)
            self.recorderMonitor = nil
        }
    }
}

// MARK: - Cleaner Tab

private struct CleanerSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("自定义清理目录") {
                if settings.cleanerCustomPaths.isEmpty {
                    Text("未添加自定义目录。打开「文件清理」时会自动按需扫描内置的开发缓存与系统缓存。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.cleanerCustomPaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                settings.cleanerCustomPaths.removeAll { $0 == path }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button("添加自定义目录…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = true
                    panel.prompt = "添加目录"
                    if panel.runModal() == .OK {
                        for url in panel.urls where !settings.cleanerCustomPaths.contains(url.path) {
                            settings.cleanerCustomPaths.append(url.path)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Modules Visibility Tab

private struct ModulesSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("界面菜单显示配置") {
                Text("自定义各个功能模块在「常驻主窗口侧边栏」和「快捷浮窗命令列表」中是否显示。全局快捷键呼出的指定浮窗仍可直接打开对应模块。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                HStack {
                    Text("功能模块")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("常驻主窗口")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 82, alignment: .center)
                    Text("快捷浮窗")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 82, alignment: .center)
                }
                .padding(.top, 4)

                ForEach(VorkcastModule.allCases) { module in
                    let section = MainSection.from(module: module)
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(section.accentColor.opacity(0.16))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Image(systemName: section.symbolName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(section.accentColor)
                            )

                        Text(module.displayName)
                            .font(.system(size: 13))

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { settings.isVisibleInMainWindow(module) },
                            set: { settings.setModule(module, inMainWindow: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .frame(width: 82, alignment: .center)

                        Toggle("", isOn: Binding(
                            get: { settings.isVisibleInFloatingPanel(module) },
                            set: { settings.setModule(module, inFloatingPanel: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .frame(width: 82, alignment: .center)
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    Spacer()
                    Button("恢复默认展示配置") {
                        settings.resetModuleVisibilityDefaults()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Agents Tab

private struct AgentsSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var agentStore: AgentSessionStore

    var body: some View {
        Form {
            Section("默认智能体") {
                Picker("审核与默认对话引擎", selection: $settings.defaultAgent) {
                    ForEach(AgentKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
            }

            Section("Hermes Agent") {
                Picker("连接方式", selection: $settings.hermesTransport) {
                    ForEach(AgentTransportMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if settings.hermesTransport == .cli {
                    HStack {
                        TextField("可执行文件路径（留空自动查找 hermes）", text: $settings.hermesBinaryPath)
                            .textFieldStyle(.roundedBorder)
                        Button("选择…") {
                            chooseBinary(for: .hermes)
                        }
                    }
                } else {
                    TextField("网关地址（如 http://127.0.0.1:9119）", text: $settings.hermesGatewayURL)
                        .textFieldStyle(.roundedBorder)
                    SecureField("API Key（可选）", text: $settings.hermesAPIKey)
                        .textFieldStyle(.roundedBorder)
                }

                healthRow(for: .hermes, title: "检测 Hermes 状态")
            }

            Section("Pi Agent") {
                Picker("连接方式", selection: $settings.piTransport) {
                    ForEach(AgentTransportMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if settings.piTransport == .cli {
                    HStack {
                        TextField("可执行文件路径（留空自动查找 pi）", text: $settings.piBinaryPath)
                            .textFieldStyle(.roundedBorder)
                        Button("选择…") {
                            chooseBinary(for: .pi)
                        }
                    }
                } else {
                    TextField("网关地址（如 http://127.0.0.1:8787）", text: $settings.piGatewayURL)
                        .textFieldStyle(.roundedBorder)
                    SecureField("API Key（可选）", text: $settings.piAPIKey)
                        .textFieldStyle(.roundedBorder)
                }

                healthRow(for: .pi, title: "检测 Pi 状态")
            }
        }
        .formStyle(.grouped)
    }

    private func healthRow(for kind: AgentKind, title: String) -> some View {
        let status = agentStore.healthByAgent[kind]
        return HStack(spacing: 10) {
            if let status {
                Circle()
                    .fill(status.isAvailable ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text("\(status.detail)（\(status.resolvedTarget)）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("尚未检测")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button(title) {
                agentStore.checkHealth(for: kind)
            }
            .controlSize(.small)
        }
    }

    private func chooseBinary(for kind: AgentKind) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择可执行文件"
        if panel.runModal() == .OK, let url = panel.url {
            switch kind {
            case .hermes:
                settings.hermesBinaryPath = url.path
            case .pi:
                settings.piBinaryPath = url.path
            }
        }
    }
}
