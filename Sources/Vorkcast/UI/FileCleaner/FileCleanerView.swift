import AppKit
import SwiftUI
import VorkcastCore

struct FileCleanerView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var settings: SettingsStore
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void
    var onAskAgent: ((String) -> Void)? = nil

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var targets: [CleanerTarget] = []
    @State private var selectedTargetID: String?
    @State private var isScanning: Bool = false
    @State private var isCleaning: Bool = false
    @State private var showConfirmAlert: Bool = false
    @State private var scanTask: Task<Void, Never>?
    @State private var keyMonitor: Any?

    private var visibleTargets: [CleanerTarget] {
        let base = targets.filter { $0.exists }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.path.localizedCaseInsensitiveContains(q)
                || $0.category.rawValue.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedTarget: CleanerTarget? {
        if let selectedTargetID, let match = visibleTargets.first(where: { $0.id == selectedTargetID }) {
            return match
        }
        return visibleTargets.first
    }

    private var selectedReclaimableBytes: Int64 {
        targets.filter { $0.exists && $0.isSelected }.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if isScanning && visibleTargets.isEmpty {
                ProgressView("正在扫描开发与系统缓存…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleTargets.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("没有匹配的缓存目录")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                splitPane
            }

            Divider()
            bottomBar
        }
        .onAppear {
            isSearchFocused = true
            startScan()
            installKeyMonitor()
        }
        .onDisappear {
            scanTask?.cancel()
            removeKeyMonitor()
        }
        .alert("确认清理已选项目？", isPresented: $showConfirmAlert) {
            Button("取消", role: .cancel) {}
            Button("立即清理", role: .destructive) {
                executeCleanup()
            }
        } message: {
            let count = targets.filter { $0.exists && $0.isSelected }.count
            let size = ByteCountFormatter.string(fromByteCount: selectedReclaimableBytes, countStyle: .file)
            Text("将清理已勾选的 \(count) 个目标，预计释放约 \(size)。")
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

            TextField("筛选清理目标…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isSearchFocused)

            if isScanning {
                ProgressView().controlSize(.small)
            }

            Text("已选: \(ByteCountFormatter.string(fromByteCount: selectedReclaimableBytes, countStyle: .file))")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.teal)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.teal.opacity(0.12), in: Capsule())

            Button {
                startScan()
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
            let leftWidth = max(260, min(340, geo.size.width * 0.44))
            HStack(spacing: 0) {
                targetList
                    .frame(width: leftWidth)

                Divider()

                if let target = selectedTarget {
                    targetDetail(target)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }
            }
        }
    }

    private var targetList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(CleanerCategory.allCases, id: \.self) { category in
                    let group = visibleTargets.filter { $0.category == category }
                    if !group.isEmpty {
                        Text(category.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 2)

                        ForEach(group) { target in
                            targetRow(target)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }

    private func targetRow(_ target: CleanerTarget) -> some View {
        let isFocused = selectedTarget?.id == target.id
        return HStack(spacing: 8) {
            Button {
                toggleSelection(target.id)
            } label: {
                Image(systemName: target.isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(target.isSelected ? Color.teal : Color.secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(target.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text("\(target.fileCount) 个文件")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Text(ByteCountFormatter.string(fromByteCount: target.sizeBytes, countStyle: .file))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isFocused ? Color.primary.opacity(0.11) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedTargetID = target.id
        }
    }

    private func targetDetail(_ target: CleanerTarget) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(target.name)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                safetyBadge(target.safetyLevel)
            }

            Text(target.description)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                detailRow("路径", target.path)
                detailRow("分类", target.category.rawValue)
                detailRow("占用大小", ByteCountFormatter.string(fromByteCount: target.sizeBytes, countStyle: .file))
                detailRow("文件数量", "\(target.fileCount)")
                detailRow("清理方式", target.trashInsteadOfDelete ? "移入废纸篓" : "仅清空目录内容")
            }

            Spacer()

            HStack {
                Button("在访达中显示") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: target.path))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button(target.isSelected ? "取消勾选" : "勾选清理") {
                    toggleSelection(target.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(16)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 75, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: label == "路径" ? .monospaced : .default))
                .textSelection(.enabled)
            Spacer()
        }
    }

    private func safetyBadge(_ level: CleanerSafetyLevel) -> some View {
        let color: Color = switch level {
        case .safe: .green
        case .moderate: .orange
        case .review: .red
        }
        return Text(level.displayName)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.teal.opacity(0.9))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("文件清理")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let onAskAgent {
                Button {
                    let prompt = FileCleanerService.buildAgentReviewPrompt(targets: visibleTargets)
                    onAskAgent(prompt)
                } label: {
                    Label("Agent 审核", systemImage: "brain.head.profile")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(visibleTargets.isEmpty)
            }

            Button {
                showConfirmAlert = true
            } label: {
                Text(isCleaning ? "清理中…" : "清理已选项")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .controlSize(.small)
            .disabled(isCleaning || selectedReclaimableBytes == 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Actions

    private func startScan() {
        scanTask?.cancel()
        isScanning = true
        let initial = FileCleanerService.defaultTargets(customPaths: settings.cleanerCustomPaths)
        scanTask = Task.detached(priority: .userInitiated) {
            let scanned = FileCleanerService.scan(targets: initial)
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.targets = scanned.sorted { $0.sizeBytes > $1.sizeBytes }
                self.isScanning = false
                if self.selectedTargetID == nil {
                    self.selectedTargetID = self.visibleTargets.first?.id
                }
            }
        }
    }

    private func toggleSelection(_ id: String) {
        guard let idx = targets.firstIndex(where: { $0.id == id }) else { return }
        targets[idx].isSelected.toggle()
    }

    private func executeCleanup() {
        isCleaning = true
        let currentTargets = targets
        Task.detached(priority: .userInitiated) {
            let report = FileCleanerService.clean(targets: currentTargets)
            await MainActor.run {
                self.isCleaning = false
                let freed = ByteCountFormatter.string(fromByteCount: report.freedBytes, countStyle: .file)
                if report.failedPaths.isEmpty {
                    router.showToast("已清理 \(report.deletedCount) 项 · 释放 \(freed)")
                } else {
                    router.showToast("已释放 \(freed)（\(report.failedPaths.count) 项跳过或无权限）")
                }
                startScan()
            }
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .cleaner else { return event }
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
