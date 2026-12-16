import AppKit
import SwiftUI
import VorkcastCore

struct ProjectLauncherView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var settings: SettingsStore
    @ObservedObject var scriptRunner: ScriptRunner
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var projects: [PackageProject] = []
    @State private var selectedProjectID: String?
    @State private var isScanning: Bool = false
    @State private var scanTask: Task<Void, Never>?
    @State private var showActionsPopover: Bool = false
    @State private var keyMonitor: Any?

    private var filteredProjects: [PackageProject] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return projects }
        return projects.filter { project in
            project.name.localizedCaseInsensitiveContains(q)
                || project.directoryPath.localizedCaseInsensitiveContains(q)
                || project.scripts.contains(where: { $0.name.localizedCaseInsensitiveContains(q) })
        }
    }

    private var selectedProject: PackageProject? {
        if let selectedProjectID, let match = filteredProjects.first(where: { $0.id == selectedProjectID }) {
            return match
        }
        return filteredProjects.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if settings.launcherScanPaths.isEmpty {
                noFoldersState
            } else if filteredProjects.isEmpty && !isScanning {
                emptyProjectsState
            } else {
                splitPane
            }

            if !scriptRunner.outputLog.isEmpty || scriptRunner.isRunning {
                Divider()
                logDrawer
            }

            Divider()
            bottomBar
        }
        .onAppear {
            isSearchFocused = true
            startScan()
            installKeyMonitor()
        }
        .onChange(of: router.presentationToken) { _, _ in
            if isInFloatingPanel {
                query = ""
                showActionsPopover = false
                selectedProjectID = filteredProjects.first?.id
                isSearchFocused = true
            }
        }
        .onDisappear {
            scanTask?.cancel()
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

            TextField("筛选 package.json 项目或脚本…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isSearchFocused)

            if isScanning {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                addWorkspaceFolder()
            } label: {
                Label("添加目录", systemImage: "folder.badge.plus")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                startScan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("重新扫描 package.json")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Split Pane

    private var splitPane: some View {
        GeometryReader { geo in
            let leftWidth = max(230, min(300, geo.size.width * 0.38))
            HStack(spacing: 0) {
                projectList
                    .frame(width: leftWidth)

                Divider()

                if let project = selectedProject {
                    projectDetail(project)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }
            }
        }
    }

    private var projectList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredProjects) { project in
                        let isSelected = selectedProject?.id == project.id
                        HStack(spacing: 8) {
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.blue)

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(project.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(project.packageManager.displayName)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.08), in: Capsule())
                                }
                                Text(abbreviateHome(project.directoryPath))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .id(project.id)
                        .onTapGesture(count: 2) {
                            selectedProjectID = project.id
                            ScriptRunner.openInEditor(directoryPath: project.directoryPath, editorApp: settings.launcherEditorApp)
                        }
                        .onTapGesture(count: 1) {
                            selectedProjectID = project.id
                        }
                    }
                }
                .padding(8)
            }
            .onChange(of: selectedProjectID) { _, newID in
                if let newID {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    private func projectDetail(_ project: PackageProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(project.name)
                        .font(.system(size: 15, weight: .semibold))
                    if let version = project.version {
                        Text("v\(version)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(project.scripts.count) 个脚本")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let desc = project.description, !desc.isEmpty {
                    Text(desc)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Text(project.directoryPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(14)

            Divider()

            if project.scripts.isEmpty {
                VStack(spacing: 6) {
                    Text("package.json 中未定义 scripts")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(project.scripts) { script in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(script.name)
                                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                    Text(script.command)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                Spacer()

                                Button("运行") {
                                    scriptRunner.runInline(project: project, script: script)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("终端运行") {
                                    ScriptRunner.runInTerminal(
                                        project: project,
                                        script: script,
                                        terminalApp: settings.launcherTerminalApp
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    // MARK: - Inline Log Drawer

    private var logDrawer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(scriptRunner.isRunning ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text("\(scriptRunner.activeProjectName ?? "") · \(scriptRunner.activeScriptName ?? "")")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if scriptRunner.isRunning {
                    Button("停止") {
                        scriptRunner.stop()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Button("清空") {
                    scriptRunner.clearLog()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(scriptRunner.outputLog)
                    .font(.system(size: 10.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 92)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.08))
    }

    // MARK: - Empty States & Bottom Bar

    private var noFoldersState: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("尚未配置扫描目录")
                .font(.system(size: 13.5, weight: .medium))
            Text("添加代码根目录（如 ~/Projects），即可扫描其中的 package.json 项目。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("添加工作区目录…") {
                addWorkspaceFolder()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyProjectsState: some View {
        VStack(spacing: 8) {
            Image(systemName: "shippingbox")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(query.isEmpty ? "未发现 package.json 文件" : "没有匹配的项目")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.blue.opacity(0.9))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("快速启动器")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let project = selectedProject {
                Button {
                    ScriptRunner.openInEditor(directoryPath: project.directoryPath, editorApp: settings.launcherEditorApp)
                } label: {
                    HStack(spacing: 5) {
                        Text("用 \(settings.launcherEditorApp) 打开")
                            .font(.system(size: 12, weight: .semibold))
                        KeyCapView("↵")
                    }
                }
                .buttonStyle(.plain)

                Divider().frame(height: 14)

                Button {
                    showActionsPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text("更多操作")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        KeyCapView("⌘")
                        KeyCapView("K")
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showActionsPopover, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        actionButton("用 \(settings.launcherEditorApp) 打开") {
                            showActionsPopover = false
                            ScriptRunner.openInEditor(directoryPath: project.directoryPath, editorApp: settings.launcherEditorApp)
                        }
                        actionButton("在访达中显示") {
                            showActionsPopover = false
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.packageJSONPath)])
                        }
                        actionButton("复制目录路径") {
                            showActionsPopover = false
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(project.directoryPath, forType: .string)
                            router.showToast("已复制路径")
                        }
                    }
                    .padding(6)
                    .frame(width: 210)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 12.5))
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions & Keyboard

    private func startScan() {
        scanTask?.cancel()
        let roots = settings.launcherScanPaths
        guard !roots.isEmpty else {
            projects = []
            return
        }
        isScanning = true
        scanTask = Task.detached(priority: .userInitiated) {
            let found = PackageProjectScanner.scan(roots: roots)
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.projects = found
                self.isScanning = false
                if self.selectedProjectID == nil {
                    self.selectedProjectID = found.first?.id
                }
            }
        }
    }

    private func addWorkspaceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加目录"
        if panel.runModal() == .OK {
            for url in panel.urls {
                if !settings.launcherScanPaths.contains(url.path) {
                    settings.launcherScanPaths.append(url.path)
                }
            }
            startScan()
        }
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func moveSelection(_ delta: Int) {
        let list = filteredProjects
        guard !list.isEmpty else { return }
        guard let currentID = selectedProjectID,
              let idx = list.firstIndex(where: { $0.id == currentID }) else {
            selectedProjectID = list.first?.id
            return
        }
        let next = max(0, min(list.count - 1, idx + delta))
        selectedProjectID = list[next].id
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .launcher else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            if mods.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "k" {
                if selectedProject != nil { showActionsPopover.toggle() }
                return nil
            }

            switch Int(event.keyCode) {
            case 125:
                moveSelection(1)
                return nil
            case 126:
                moveSelection(-1)
                return nil
            case 36, 76:
                if !showActionsPopover, let project = selectedProject {
                    ScriptRunner.openInEditor(directoryPath: project.directoryPath, editorApp: settings.launcherEditorApp)
                    return nil
                }
            case 53:
                if showActionsPopover {
                    showActionsPopover = false
                    return nil
                } else if isInFloatingPanel {
                    onBack()
                    return nil
                } else if !query.isEmpty {
                    query = ""
                    return nil
                }
            default:
                break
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
