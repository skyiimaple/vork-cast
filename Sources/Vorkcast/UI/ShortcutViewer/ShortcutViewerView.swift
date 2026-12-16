import AppKit
import SwiftUI
import VorkcastCore

struct ShortcutViewerView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var settings: SettingsStore
    let customShortcutsDirectory: URL
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void
    let onDismiss: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var groups: [AppShortcutGroup] = []
    @State private var runningApps: [NSRunningApplication] = []
    @State private var selectedTargetPID: pid_t?
    @State private var hasAccessibility: Bool = PermissionChecker.checkAccessibility(prompt: false)
    @State private var isLoading: Bool = false
    @State private var keyMonitor: Any?

    private var filteredGroups: [AppShortcutGroup] {
        ShortcutInspector.filter(groups: groups, query: query)
    }

    private var totalShortcutCount: Int {
        filteredGroups.reduce(0) { $0 + $1.shortcuts.count }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if !hasAccessibility && filteredGroups.isEmpty {
                accessibilityPromptView
            } else if isLoading {
                ProgressView("正在读取当前应用菜单快捷键…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredGroups.isEmpty {
                emptyState
            } else {
                shortcutColumns
            }

            Divider()
            bottomBar
        }
        .onAppear {
            isSearchFocused = true
            refreshRunningApps()
            inspectTargetApp()
            installKeyMonitor()
        }
        .onChange(of: router.presentationToken) { _, _ in
            if isInFloatingPanel {
                query = ""
                hasAccessibility = PermissionChecker.checkAccessibility(prompt: false)
                refreshRunningApps()
                inspectTargetApp()
                isSearchFocused = true
            }
        }
        .onChange(of: selectedTargetPID) { _, _ in
            if !isInFloatingPanel {
                inspectTargetApp()
            }
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            if isInFloatingPanel {
                Button(action: onBack) {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Image(systemName: "arrow.left")
                                .font(.system(size: 11, weight: .semibold))
                        )
                }
                .buttonStyle(.plain)
            }

            if isInFloatingPanel {
                if let app = router.previousApp {
                    HStack(spacing: 6) {
                        if let icon = app.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 18, height: 18)
                                .cornerRadius(4)
                        }
                        Text(app.localizedName ?? "当前应用")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
            } else {
                Picker("目标应用", selection: $selectedTargetPID) {
                    ForEach(runningApps, id: \.processIdentifier) { app in
                        Text(app.localizedName ?? "未知应用")
                            .tag(Optional(app.processIdentifier))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 190)
            }

            TextField("搜索快捷键或菜单名称…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .focused($isSearchFocused)

            Button {
                refreshRunningApps()
                inspectTargetApp()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Shortcuts Grid

    private var shortcutColumns: some View {
        GeometryReader { geo in
            let columnCount = geo.size.width >= 900 ? 3 : 2
            let distributed = balancedColumns(from: filteredGroups, columnCount: columnCount)
            let topAnchorID = "shortcuts-list-top"

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: 0)
                            .id(topAnchorID)

                        HStack(alignment: .top, spacing: 12) {
                            ForEach(0..<distributed.count, id: \.self) { colIdx in
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(distributed[colIdx]) { group in
                                        shortcutCard(group)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        }
                        .padding(14)
                    }
                }
                .onChange(of: router.presentationToken) { _, _ in
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        proxy.scrollTo(topAnchorID, anchor: .top)
                    }
                }
            }
        }
    }

    private func balancedColumns(from groups: [AppShortcutGroup], columnCount: Int) -> [[AppShortcutGroup]] {
        let count = max(1, columnCount)
        var columns: [[AppShortcutGroup]] = Array(repeating: [], count: count)
        var weights: [Double] = Array(repeating: 0, count: count)

        for group in groups {
            let targetIndex = weights.indices.min(by: { weights[$0] < weights[$1] }) ?? 0
            columns[targetIndex].append(group)
            weights[targetIndex] += 2.4 + Double(group.shortcuts.count)
        }
        return columns
    }

    private func shortcutCard(_ group: AppShortcutGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(group.sectionName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(group.shortcuts.count)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Divider()
                .padding(.bottom, 1)

            ForEach(group.shortcuts) { item in
                HStack(spacing: 8) {
                    Text(item.breadcrumb)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 6)
                    Text(item.shortcutDisplay)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }

    private var accessibilityPromptView: some View {
        VStack(spacing: 10) {
            Image(systemName: "hand.raised.circle")
                .font(.system(size: 30))
                .foregroundStyle(.orange)
            Text("需要辅助功能权限")
                .font(.system(size: 14, weight: .semibold))
            Text("Vorkcast 需要通过 macOS 辅助功能按需读取当前前台应用的菜单快捷键。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                Button("打开辅助功能设置") {
                    _ = PermissionChecker.checkAccessibility(prompt: true)
                    PermissionChecker.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("重新检测") {
                    inspectTargetApp()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("未读取到菜单快捷键")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            if let bundleID = activeTargetApp?.bundleIdentifier {
                Text("可添加自定义快捷键补充文件: ~/Library/Application Support/Vorkcast/shortcuts/\(bundleID).json")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.indigo.opacity(0.9))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "keyboard.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("当前应用快捷键")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("共 \(totalShortcutCount) 个快捷键")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            Divider().frame(height: 14)

            HStack(spacing: 4) {
                Text("呼出热键")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                KeyCapView(settings.shortcutsHotkey.displayString)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private var activeTargetApp: NSRunningApplication? {
        if isInFloatingPanel {
            return router.previousApp
        }
        if let pid = selectedTargetPID,
           let matched = runningApps.first(where: { $0.processIdentifier == pid }) {
            return matched
        }
        return router.previousApp ?? runningApps.first
    }

    private func refreshRunningApps() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != selfPID }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
        runningApps = apps

        if !isInFloatingPanel {
            if let pid = selectedTargetPID, apps.contains(where: { $0.processIdentifier == pid }) {
                return
            }
            if let prev = router.previousApp, apps.contains(where: { $0.processIdentifier == prev.processIdentifier }) {
                selectedTargetPID = prev.processIdentifier
            } else {
                selectedTargetPID = apps.first?.processIdentifier
            }
        }
    }

    private func inspectTargetApp() {
        hasAccessibility = PermissionChecker.checkAccessibility(prompt: false)
        guard let target = activeTargetApp else {
            groups = []
            return
        }
        let pid = target.processIdentifier
        let bundleID = target.bundleIdentifier
        let customDir = customShortcutsDirectory
        isLoading = true

        Task.detached(priority: .userInitiated) {
            let inspected = ShortcutInspector.inspect(
                pid: pid,
                bundleID: bundleID,
                customShortcutsDirectory: customDir
            )
            await MainActor.run {
                self.groups = inspected
                self.isLoading = false
            }
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .shortcuts else { return event }
            if Int(event.keyCode) == 53 { // Escape
                if !query.isEmpty {
                    query = ""
                    return nil
                } else if isInFloatingPanel {
                    onDismiss()
                    return nil
                }
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
