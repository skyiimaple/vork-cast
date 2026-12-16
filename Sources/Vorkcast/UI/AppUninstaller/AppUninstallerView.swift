import AppKit
import SwiftUI
import VorkcastCore

enum UninstallerMode: String, CaseIterable, Identifiable {
    case apps = "已安装应用"
    case leftovers = "卸载残留检查"

    var id: String { rawValue }
}

struct AppUninstallerView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var settings: SettingsStore
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void
    var onAskAgent: ((String) -> Void)? = nil

    @FocusState private var isSearchFocused: Bool
    @State private var mode: UninstallerMode = .apps
    @State private var query: String = ""

    @State private var apps: [InstalledApp] = []
    @State private var selectedAppID: String?
    @State private var orphanGroups: [OrphanGroup] = []
    @State private var selectedOrphanID: String?

    @State private var inspectedItems: [LeftoverItem] = []
    @State private var inspectedTargetName: String = ""
    @State private var isShowingKeywordResults: Bool = false
    @State private var showAllCheckedOrphans: Bool = false
    @State private var isScanningLeft: Bool = false
    @State private var isInspectingRight: Bool = false
    @State private var isCalculatingSizes: Bool = false
    @State private var inspectTask: Task<Void, Never>?
    @State private var sizeTask: Task<Void, Never>?
    @State private var isRemoving: Bool = false
    @State private var showRemoveAlert: Bool = false
    @State private var keyMonitor: Any?

    private var filteredApps: [InstalledApp] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.bundleID.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredOrphans: [OrphanGroup] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return orphanGroups }
        return orphanGroups.filter {
            $0.inferredName.localizedCaseInsensitiveContains(q)
                || $0.inferredBundleID.localizedCaseInsensitiveContains(q)
                || $0.items.contains(where: { $0.path.localizedCaseInsensitiveContains(q) })
        }
    }

    private var isMultiSelectOrphanMode: Bool {
        mode == .leftovers && !isShowingKeywordResults
    }

    private var focusedOrphanGroup: OrphanGroup? {
        guard let selectedOrphanID else { return orphanGroups.first }
        return orphanGroups.first(where: { $0.id == selectedOrphanID }) ?? orphanGroups.first
    }

    private var displayedRightItems: [LeftoverItem] {
        if isMultiSelectOrphanMode {
            if showAllCheckedOrphans {
                return selectedItems
            }
            return focusedOrphanGroup?.items ?? []
        }
        return inspectedItems
    }

    private var currentRightTitle: String {
        if isMultiSelectOrphanMode {
            if showAllCheckedOrphans {
                return "全部已选残留"
            }
            return focusedOrphanGroup?.inferredName ?? inspectedTargetName
        }
        return inspectedTargetName
    }

    private var checkedOrphanGroupCount: Int {
        orphanGroups.filter { $0.items.contains(where: \.isSelected) }.count
    }

    private var allFilteredOrphansSelected: Bool {
        guard !filteredOrphans.isEmpty else { return false }
        return filteredOrphans.allSatisfy { group in
            !group.items.isEmpty && group.items.allSatisfy(\.isSelected)
        }
    }

    private var selectedItems: [LeftoverItem] {
        if isMultiSelectOrphanMode {
            return orphanGroups.flatMap(\.items).filter(\.isSelected)
        }
        return inspectedItems.filter(\.isSelected)
    }

    private var selectedTotalSize: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var selectedAdminCount: Int {
        selectedItems.filter(\.requiresAdmin).count
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            splitPane
            Divider()
            bottomBar
        }
        .onAppear {
            isSearchFocused = true
            loadApps()
            installKeyMonitor()
        }
        .onDisappear {
            inspectTask?.cancel()
            sizeTask?.cancel()
            removeKeyMonitor()
        }
        .onChange(of: mode) { _, newMode in
            inspectTask?.cancel()
            sizeTask?.cancel()
            isCalculatingSizes = false
            inspectedItems = []
            selectedAppID = nil
            isShowingKeywordResults = false
            showAllCheckedOrphans = false
            if newMode == .apps {
                loadApps()
            } else {
                loadOrphans()
            }
        }
        .alert("确认移除所选项目？", isPresented: $showRemoveAlert) {
            Button("取消", role: .cancel) {}
            Button("确认移除", role: .destructive) {
                executeRemoval()
            }
        } message: {
            let sizeStr = ByteCountFormatter.string(fromByteCount: selectedTotalSize, countStyle: .file)
            if selectedAdminCount > 0 {
                Text("将移除 \(selectedItems.count) 项（\(sizeStr)），其中包含 \(selectedAdminCount) 项系统/Root 级条目，会弹出一次管理员授权。")
            } else {
                Text("将停止匹配的用户进程/服务，并将 \(selectedItems.count) 项（\(sizeStr)）移入废纸篓。")
            }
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

            Picker("", selection: $mode) {
                ForEach(UninstallerMode.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)

            TextField(
                mode == .apps ? "搜索已安装应用…" : "搜索或输入已卸载应用名（如 clash-verge-rev）…",
                text: $query
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .focused($isSearchFocused)
            .onSubmit {
                if mode == .leftovers {
                    runKeywordLeftoverCheck()
                }
            }

            if mode == .leftovers && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("按关键词排查") {
                    runKeywordLeftoverCheck()
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
                .controlSize(.small)
            }

            Button {
                if mode == .apps { loadApps() } else { loadOrphans() }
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

    // MARK: - Split Pane

    private var splitPane: some View {
        GeometryReader { geo in
            let leftWidth = max(230, min(285, geo.size.width * 0.36))
            HStack(spacing: 0) {
                leftPane
                    .frame(width: leftWidth)

                Divider()

                rightPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var leftPane: some View {
        if isScanningLeft {
            ProgressView(mode == .apps ? "正在读取应用程序…" : "正在扫描系统残留…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mode == .apps {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredApps) { app in
                        let isSelected = selectedAppID == app.id
                        HStack(spacing: 8) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.appURL.path))
                                .resizable()
                                .frame(width: 22, height: 22)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text(app.bundleID.isEmpty ? app.appURL.lastPathComponent : app.bundleID)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectApp(app)
                        }
                    }
                }
                .padding(8)
            }
        } else {
            VStack(spacing: 0) {
                if !filteredOrphans.isEmpty {
                    HStack {
                        Text("已选 \(checkedOrphanGroupCount) / \(orphanGroups.count) 组")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(allFilteredOrphansSelected ? "取消全选" : "全选") {
                            toggleAllFilteredOrphans()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.pink)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)

                    Divider()
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                runKeywordLeftoverCheck()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "magnifyingglass.circle.fill")
                                        .foregroundStyle(.pink)
                                    Text("扫描「\(query.trimmingCharacters(in: .whitespacesAndNewlines))」的残留")
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.pink.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, 4)
                        }

                        ForEach(filteredOrphans) { group in
                            orphanRow(group)
                        }

                        if filteredOrphans.isEmpty && query.isEmpty {
                            Text("未发现明显的孤儿 LaunchDaemon 或反向域名残留。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(14)
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func orphanRow(_ group: OrphanGroup) -> some View {
        let isFocused = selectedOrphanID == group.id && !isShowingKeywordResults
        let selectedCount = group.items.filter(\.isSelected).count
        let symbolName: String
        let symbolColor: Color
        if selectedCount == 0 {
            symbolName = "square"
            symbolColor = .secondary
        } else if selectedCount == group.items.count {
            symbolName = "checkmark.square.fill"
            symbolColor = .pink
        } else {
            symbolName = "minus.square.fill"
            symbolColor = .orange
        }

        return HStack(spacing: 8) {
            Button {
                toggleOrphanGroupSelection(group.id)
            } label: {
                Image(systemName: symbolName)
                    .font(.system(size: 14))
                    .foregroundStyle(symbolColor)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(group.inferredName)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text("\(group.items.count) 项 · \(group.inferredBundleID)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isFocused ? Color.primary.opacity(0.11) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectOrphanGroup(group)
        }
    }

    @ViewBuilder
    private var rightPane: some View {
        if isInspectingRight {
            ProgressView("正在扫描进程、LaunchDaemons 与缓存…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayedRightItems.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "trash.slash")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text(mode == .apps ? "选择左侧应用，查看其关联文件与后台服务" : "勾选或点击左侧残留项，或在顶部输入已卸载的应用名排查")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rightItems = displayedRightItems
            let allRightSelected = !rightItems.isEmpty && rightItems.allSatisfy(\.isSelected)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentRightTitle)
                            .font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 6) {
                            Text("当前展示 \(rightItems.count) 项 · 总已选 \(selectedItems.count) 项 (\(ByteCountFormatter.string(fromByteCount: selectedTotalSize, countStyle: .file)))")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            if isCalculatingSizes {
                                Text("· 计算大小中…")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    Spacer()

                    if isShowingKeywordResults {
                        Button("返回残留列表") {
                            isShowingKeywordResults = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else if isMultiSelectOrphanMode && !selectedItems.isEmpty {
                        Button(showAllCheckedOrphans ? "查看当前组" : "查看全部已选 (\(selectedItems.count))") {
                            showAllCheckedOrphans.toggle()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Button(allRightSelected ? "取消全选" : "全选当前") {
                        toggleDisplayedRightItemsSelection()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(rightItems) { item in
                            leftoverRow(item)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func leftoverRow(_ item: LeftoverItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                toggleItem(item.id)
            } label: {
                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(item.isSelected ? Color.pink : Color.secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.kind.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    confidenceBadge(item.confidence)

                    if item.requiresAdmin {
                        Label("管理员", systemImage: "lock.shield.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    if item.sizeBytes > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(item.path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Text(item.reason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
    }

    private func confidenceBadge(_ confidence: MatchConfidence) -> some View {
        let color: Color = switch confidence {
        case .high: .green
        case .medium: .blue
        case .low: .orange
        }
        return Text(confidence.displayName)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.pink.opacity(0.9))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "trash.slash.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("应用卸载与残留检查")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let onAskAgent {
                Button {
                    let targetName = currentRightTitle.isEmpty ? "选中项" : currentRightTitle
                    let prompt = AppUninstallerService.buildAgentReviewPrompt(targetName: targetName, items: displayedRightItems)
                    onAskAgent(prompt)
                } label: {
                    Label("Agent 审核", systemImage: "brain.head.profile")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(displayedRightItems.isEmpty)
            }

            Button {
                showRemoveAlert = true
            } label: {
                Text(isRemoving ? "正在清理…" : "清理已选项 (\(selectedItems.count))")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.pink)
            .controlSize(.small)
            .disabled(isRemoving || selectedItems.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Actions

    private func loadApps() {
        inspectTask?.cancel()
        sizeTask?.cancel()
        isCalculatingSizes = false
        isScanningLeft = true
        Task.detached(priority: .userInitiated) {
            let list = AppUninstallerService.listInstalledApps(computeSizes: false)
            await MainActor.run {
                self.apps = list
                self.isScanningLeft = false
            }
        }
    }

    private func loadOrphans() {
        inspectTask?.cancel()
        sizeTask?.cancel()
        isCalculatingSizes = false
        isScanningLeft = true
        isShowingKeywordResults = false
        showAllCheckedOrphans = false
        inspectTask = Task.detached(priority: .userInitiated) {
            let rawGroups = AppUninstallerService.scanOrphans(computeSizes: false)
            if Task.isCancelled { return }
            // Start unchecked in multi-select mode so users explicitly choose which orphan entries to clean.
            let groups = rawGroups.map { group -> OrphanGroup in
                let uncheckedItems = group.items.map { item in
                    var copy = item
                    copy.isSelected = false
                    return copy
                }
                return OrphanGroup(
                    inferredName: group.inferredName,
                    inferredBundleID: group.inferredBundleID,
                    items: uncheckedItems
                )
            }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.orphanGroups = groups
                self.isScanningLeft = false
                self.selectedOrphanID = groups.first?.id
                self.inspectedTargetName = groups.first?.inferredName ?? ""
                self.startBackgroundOrphanSizing(groups: groups)
            }
        }
    }

    private func selectApp(_ app: InstalledApp) {
        inspectTask?.cancel()
        sizeTask?.cancel()
        isCalculatingSizes = false
        selectedAppID = app.id
        inspectedTargetName = app.name
        isInspectingRight = true
        inspectTask = Task.detached(priority: .userInitiated) {
            let items = AppUninstallerService.inspectApp(app, computeSizes: false)
            if Task.isCancelled { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.inspectedItems = items
                self.isInspectingRight = false
                self.startBackgroundInspectedSizing(items: items)
            }
        }
    }

    private func selectOrphanGroup(_ group: OrphanGroup) {
        isShowingKeywordResults = false
        showAllCheckedOrphans = false
        selectedOrphanID = group.id
        inspectedTargetName = group.inferredName
    }

    private func runKeywordLeftoverCheck() {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        inspectTask?.cancel()
        sizeTask?.cancel()
        isCalculatingSizes = false
        inspectedTargetName = keyword
        isShowingKeywordResults = true
        showAllCheckedOrphans = false
        isInspectingRight = true
        inspectTask = Task.detached(priority: .userInitiated) {
            let items = AppUninstallerService.inspectByKeyword(keyword, computeSizes: false)
            if Task.isCancelled { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.inspectedItems = items
                self.isInspectingRight = false
                if items.isEmpty {
                    router.showToast("未发现「\(keyword)」的残留文件或服务")
                } else {
                    self.startBackgroundInspectedSizing(items: items)
                }
            }
        }
    }

    private func startBackgroundInspectedSizing(items: [LeftoverItem]) {
        sizeTask?.cancel()
        let targets = items.filter { $0.kind != .runningProcess }
        guard !targets.isEmpty else {
            isCalculatingSizes = false
            return
        }
        isCalculatingSizes = true
        sizeTask = Task.detached(priority: .utility) {
            for item in targets {
                if Task.isCancelled { return }
                let bytes = AppUninstallerService.computeSize(at: item.path)
                if Task.isCancelled { return }
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    if let idx = self.inspectedItems.firstIndex(where: { $0.id == item.id }) {
                        self.inspectedItems[idx].sizeBytes = bytes
                    }
                }
            }
            await MainActor.run {
                if !Task.isCancelled {
                    self.isCalculatingSizes = false
                }
            }
        }
    }

    private func startBackgroundOrphanSizing(groups: [OrphanGroup]) {
        sizeTask?.cancel()
        let pairs: [(groupID: String, itemID: String, path: String)] = groups.flatMap { group in
            group.items.compactMap { item in
                guard item.kind != .runningProcess else { return nil }
                return (group.id, item.id, item.path)
            }
        }
        guard !pairs.isEmpty else {
            isCalculatingSizes = false
            return
        }
        isCalculatingSizes = true
        sizeTask = Task.detached(priority: .utility) {
            for entry in pairs {
                if Task.isCancelled { return }
                let bytes = AppUninstallerService.computeSize(at: entry.path)
                if Task.isCancelled { return }
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    if let gIdx = self.orphanGroups.firstIndex(where: { $0.id == entry.groupID }),
                       let iIdx = self.orphanGroups[gIdx].items.firstIndex(where: { $0.id == entry.itemID }) {
                        self.orphanGroups[gIdx].items[iIdx].sizeBytes = bytes
                        self.orphanGroups[gIdx].totalSizeBytes = self.orphanGroups[gIdx].items.reduce(0) { $0 + $1.sizeBytes }
                    }
                }
            }
            await MainActor.run {
                if !Task.isCancelled {
                    self.isCalculatingSizes = false
                }
            }
        }
    }

    private func toggleOrphanGroupSelection(_ groupID: String) {
        isShowingKeywordResults = false
        guard let gIdx = orphanGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let shouldSelect = !orphanGroups[gIdx].items.allSatisfy(\.isSelected)
        for iIdx in orphanGroups[gIdx].items.indices {
            orphanGroups[gIdx].items[iIdx].isSelected = shouldSelect
        }
        selectedOrphanID = groupID
    }

    private func toggleAllFilteredOrphans() {
        isShowingKeywordResults = false
        let targetIDs = Set(filteredOrphans.map(\.id))
        let shouldSelect = !allFilteredOrphansSelected
        for gIdx in orphanGroups.indices where targetIDs.contains(orphanGroups[gIdx].id) {
            for iIdx in orphanGroups[gIdx].items.indices {
                orphanGroups[gIdx].items[iIdx].isSelected = shouldSelect
            }
        }
        if !shouldSelect && showAllCheckedOrphans {
            showAllCheckedOrphans = false
        }
    }

    private func toggleDisplayedRightItemsSelection() {
        if isMultiSelectOrphanMode {
            if showAllCheckedOrphans {
                let ids = Set(displayedRightItems.map(\.id))
                let shouldSelect = !displayedRightItems.allSatisfy(\.isSelected)
                for gIdx in orphanGroups.indices {
                    for iIdx in orphanGroups[gIdx].items.indices where ids.contains(orphanGroups[gIdx].items[iIdx].id) {
                        orphanGroups[gIdx].items[iIdx].isSelected = shouldSelect
                    }
                }
                if !shouldSelect { showAllCheckedOrphans = false }
            } else if let groupID = focusedOrphanGroup?.id {
                toggleOrphanGroupSelection(groupID)
            }
        } else {
            let selectAll = !inspectedItems.allSatisfy(\.isSelected)
            for idx in inspectedItems.indices {
                inspectedItems[idx].isSelected = selectAll
            }
        }
    }

    private func toggleItem(_ id: String) {
        if isMultiSelectOrphanMode {
            for gIdx in orphanGroups.indices {
                if let iIdx = orphanGroups[gIdx].items.firstIndex(where: { $0.id == id }) {
                    orphanGroups[gIdx].items[iIdx].isSelected.toggle()
                    if showAllCheckedOrphans && selectedItems.isEmpty {
                        showAllCheckedOrphans = false
                    }
                    return
                }
            }
        } else {
            guard let idx = inspectedItems.firstIndex(where: { $0.id == id }) else { return }
            inspectedItems[idx].isSelected.toggle()
        }
    }

    private func executeRemoval() {
        isRemoving = true
        let itemsToRemove = selectedItems
        Task.detached(priority: .userInitiated) {
            let result = AppUninstallerService.remove(items: itemsToRemove)
            await MainActor.run {
                self.isRemoving = false
                if result.cancelledByUser {
                    router.showToast("已取消管理员授权")
                    return
                }
                let freed = ByteCountFormatter.string(fromByteCount: result.freedBytes, countStyle: .file)
                if result.failedItems.isEmpty {
                    router.showToast("已移除 \(result.removedCount) 项 · 释放 \(freed)")
                } else {
                    router.showToast("已移除 \(result.removedCount) 项，\(result.failedItems.count) 项失败")
                }
                if mode == .apps {
                    selectedAppID = nil
                    loadApps()
                } else {
                    loadOrphans()
                }
            }
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .uninstaller else { return event }
            if Int(event.keyCode) == 53 {
                if isInFloatingPanel {
                    onBack()
                    return nil
                } else if !query.isEmpty {
                    query = ""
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
