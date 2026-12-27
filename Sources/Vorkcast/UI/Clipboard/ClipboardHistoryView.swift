import AppKit
import SwiftUI
import VorkcastCore

enum ClipboardTypeFilter: String, CaseIterable, Identifiable {
    case all = "全部类型"
    case text = "文本"
    case image = "图片"
    case link = "链接"
    case file = "文件"

    var id: String { rawValue }

    var contentType: ClipboardContentType? {
        switch self {
        case .all: return nil
        case .text: return .text
        case .image: return .image
        case .link: return .link
        case .file: return .file
        }
    }
}

struct ClipboardHistoryView: View {
    @ObservedObject var router: AppRouter
    let store: ClipboardStore
    @ObservedObject var monitor: ClipboardMonitor
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void
    let onDismiss: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var filter: ClipboardTypeFilter = .all
    @State private var items: [ClipboardItem] = []
    @State private var selectedItemID: Int64?
    @State private var showActionsPopover: Bool = false
    @State private var hasAccessibility: Bool = PermissionChecker.checkAccessibility(prompt: false)
    @State private var suppressScrollAnimation: Bool = false
    @State private var keyMonitor: Any?

    private var groupedSections: [(section: ClipboardDateSection, items: [ClipboardItem])] {
        ClipboardItem.grouped(items)
    }

    private var displayedItems: [ClipboardItem] {
        groupedSections.flatMap(\.items)
    }

    private var selectedItem: ClipboardItem? {
        if let selectedItemID, let match = displayedItems.first(where: { $0.id == selectedItemID }) {
            return match
        }
        return displayedItems.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if isInFloatingPanel && !hasAccessibility {
                accessibilityBanner
                Divider()
            }

            if items.isEmpty {
                emptyState
            } else {
                splitPane
            }

            Divider()
            bottomBar
        }
        .onAppear {
            hasAccessibility = PermissionChecker.checkAccessibility(prompt: false)
            suppressScrollAnimation = true
            reloadItems(selectFirst: true)
            DispatchQueue.main.async { suppressScrollAnimation = false }
            focusSearchField()
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: router.resetToken) { _, _ in
            guard isInFloatingPanel else { return }
            suppressScrollAnimation = true
            query = ""
            filter = .all
            showActionsPopover = false
            reloadItems(selectFirst: true)
            DispatchQueue.main.async { suppressScrollAnimation = false }
        }
        .onChange(of: router.presentationToken) { _, _ in
            hasAccessibility = PermissionChecker.checkAccessibility(prompt: false)
            suppressScrollAnimation = true
            if isInFloatingPanel {
                query = ""
                filter = .all
                showActionsPopover = false
                reloadItems(selectFirst: true)
                focusSearchField()
            } else if query.isEmpty && filter == .all {
                reloadItems(selectFirst: true)
            }
            DispatchQueue.main.async { suppressScrollAnimation = false }
        }
        .onChange(of: query) { _, _ in reloadItems() }
        .onChange(of: filter) { _, _ in reloadItems() }
        .onChange(of: monitor.lastChangeToken) { _, _ in
            suppressScrollAnimation = true
            reloadItems(selectFirst: query.isEmpty)
            DispatchQueue.main.async { suppressScrollAnimation = false }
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
                .help("返回主菜单 (Esc)")
            }

            TextField("输入关键字筛选粘贴板记录…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isSearchFocused)
                .onSubmit {
                    if let item = selectedItem {
                        pasteItem(item)
                    }
                }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Picker("", selection: $filter) {
                ForEach(ClipboardTypeFilter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 120)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Split Pane

    private var splitPane: some View {
        GeometryReader { geo in
            let leftWidth = max(240, min(320, geo.size.width * 0.39))
            HStack(spacing: 0) {
                leftList
                    .frame(width: leftWidth)

                Divider()

                if let item = selectedItem {
                    rightPreview(item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }
            }
        }
    }

    private var leftList: some View {
        let topAnchorID = "clipboard-list-top"
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Color.clear
                        .frame(height: 0)
                        .id(topAnchorID)

                    ForEach(groupedSections, id: \.section) { group in
                        Text(group.section.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 3)

                        ForEach(group.items) { item in
                            ClipboardRowView(
                                item: item,
                                store: store,
                                isSelected: selectedItem?.id == item.id
                            )
                            .id(item.id)
                            .onTapGesture(count: 2) {
                                selectedItemID = item.id
                                pasteItem(item)
                            }
                            .onTapGesture(count: 1) {
                                selectedItemID = item.id
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onAppear {
                scrollInstantly(proxy, to: topAnchorID, anchor: .top)
            }
            .onChange(of: router.resetToken) { _, _ in
                if isInFloatingPanel {
                    scrollInstantly(proxy, to: topAnchorID, anchor: .top)
                }
            }
            .onChange(of: router.presentationToken) { _, _ in
                scrollInstantly(proxy, to: topAnchorID, anchor: .top)
            }
            .onChange(of: selectedItemID) { _, newID in
                if let newID {
                    let shouldAnimate = !suppressScrollAnimation
                    suppressScrollAnimation = false
                    if newID == displayedItems.first?.id {
                        scroll(proxy, to: topAnchorID, anchor: .top, animated: shouldAnimate)
                    } else {
                        scroll(proxy, to: newID, anchor: .center, animated: shouldAnimate)
                    }
                }
            }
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
            withAnimation(.easeOut(duration: 0.08)) {
                proxy.scrollTo(id, anchor: anchor)
            }
        } else {
            scrollInstantly(proxy, to: id, anchor: anchor)
        }
    }

    private func rightPreview(_ item: ClipboardItem) -> some View {
        VStack(spacing: 0) {
            // Preview Area
            ScrollView {
                previewContent(for: item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Information Table (matches Raycast style metadata)
            VStack(alignment: .leading, spacing: 0) {
                Text("详细信息")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                infoRow(label: "来源应用") {
                    HStack(spacing: 6) {
                        if let appIcon = sourceAppIcon(for: item) {
                            Image(nsImage: appIcon)
                                .resizable()
                                .frame(width: 15, height: 15)
                                .cornerRadius(3)
                        }
                        Text(item.sourceAppName ?? "未知应用")
                            .font(.system(size: 12))
                            .lineLimit(1)
                    }
                }

                Divider().padding(.horizontal, 14)

                infoRow(label: "内容类型") {
                    Text(item.formattedTypeDescription)
                        .font(.system(size: 12))
                }

                if item.contentType == .text || item.contentType == .link {
                    Divider().padding(.horizontal, 14)
                    infoRow(label: "字符数") {
                        Text("\(item.characterCount)")
                            .font(.system(size: 12).monospacedDigit())
                    }
                    Divider().padding(.horizontal, 14)
                    infoRow(label: "词数") {
                        Text("\(item.wordCount)")
                            .font(.system(size: 12).monospacedDigit())
                    }
                } else {
                    Divider().padding(.horizontal, 14)
                    infoRow(label: "文件大小") {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file))
                            .font(.system(size: 12).monospacedDigit())
                    }
                }

                Divider().padding(.horizontal, 14)

                infoRow(label: "复制时间") {
                    Text(formatCopiedDate(item.copiedAt))
                        .font(.system(size: 12))
                }
            }
            .padding(.bottom, 6)
            .background(Color.primary.opacity(0.02))
        }
    }

    @ViewBuilder
    private func previewContent(for item: ClipboardItem) -> some View {
        switch item.contentType {
        case .text:
            Text(item.textContent ?? "")
                .font(.system(size: 12.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .link:
            VStack(alignment: .leading, spacing: 10) {
                if let urlStr = item.textContent, let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    Link(destination: url) {
                        Text(urlStr)
                            .font(.system(size: 13))
                            .underline()
                            .multilineTextAlignment(.leading)
                    }
                } else {
                    Text(item.textContent ?? "")
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                }
            }

        case .file:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(item.filePaths, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .font(.system(size: 12.5, weight: .medium))
                            Text(path)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }

        case .image:
            if let url = store.imageURL(for: item),
               let nsImage = NSImage(contentsOf: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
            } else {
                Text("磁盘上的图片文件已不存在")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func infoRow<Content: View>(label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            value()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
            Text("未获得「辅助功能」权限（重新打包后需在系统设置中移除并重新勾选 Vorkcast），目前仅复制到剪贴板")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            Button("去授权") {
                _ = PermissionChecker.checkAccessibility(prompt: true)
                PermissionChecker.openAccessibilitySettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.08))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(query.isEmpty ? "暂无粘贴板记录" : "没有匹配的记录")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("在系统任意位置复制文本、链接、图片或文件，都会自动记录到这里。")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.red.opacity(0.88))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("粘贴板历史")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let item = selectedItem {
                Button {
                    pasteItem(item)
                } label: {
                    HStack(spacing: 6) {
                        Text(router.previousAppName.map { "粘贴到 \($0)" } ?? "复制到剪贴板")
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
                    actionsMenu(for: item)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func actionsMenu(for item: ClipboardItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            actionButton("粘贴到原应用", shortcut: "↵") {
                showActionsPopover = false
                pasteItem(item)
            }
            actionButton("仅复制", shortcut: "⌘C") {
                showActionsPopover = false
                copyOnly(item)
            }
            actionButton(item.isPinned ? "取消置顶" : "置顶条目", shortcut: "⌘P") {
                showActionsPopover = false
                togglePin(item)
            }
            Divider().padding(.vertical, 3)
            actionButton("删除此条目", shortcut: "⌘⌫", destructive: true) {
                showActionsPopover = false
                deleteItem(item)
            }
            actionButton("清空未置顶记录", shortcut: nil, destructive: true) {
                showActionsPopover = false
                clearUnpinned()
            }
        }
        .padding(6)
        .frame(width: 220)
    }

    private func actionButton(
        _ title: String,
        shortcut: String?,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions & Helpers

    private func focusSearchField() {
        isSearchFocused = true
    }

    private func reloadItems(selectFirst: Bool = false) {
        items = (try? store.fetch(query: query, filterType: filter.contentType, limit: 250)) ?? []
        let ordered = displayedItems
        if selectFirst {
            selectedItemID = ordered.first?.id
            return
        }
        if let selectedItemID, ordered.contains(where: { $0.id == selectedItemID }) {
            return
        }
        selectedItemID = ordered.first?.id
    }

    private func pasteItem(_ item: ClipboardItem) {
        if !isInFloatingPanel {
            copyOnly(item)
            return
        }
        let outcome = PasteService.pasteToPreviousApp(
            item: item,
            store: store,
            monitor: monitor,
            previousApp: router.previousApp,
            hidePanel: onDismiss
        )
        if outcome == .copiedOnlyNeedsAccessibility {
            hasAccessibility = false
        }
    }

    private func copyOnly(_ item: ClipboardItem) {
        _ = PasteService.copyToPasteboard(item: item, store: store, monitor: monitor)
        router.showToast("已复制到剪贴板")
    }

    private func togglePin(_ item: ClipboardItem) {
        try? store.togglePin(id: item.id)
        reloadItems()
    }

    private func deleteItem(_ item: ClipboardItem) {
        let before = displayedItems
        let currentIndex = before.firstIndex(where: { $0.id == item.id })
        try? store.delete(id: item.id)
        reloadItems()
        let after = displayedItems
        if let currentIndex, !after.isEmpty {
            let nextIndex = min(currentIndex, after.count - 1)
            selectedItemID = after[nextIndex].id
        }
    }

    private func clearUnpinned() {
        try? store.clearUnpinned()
        reloadItems()
    }

    private func sourceAppIcon(for item: ClipboardItem) -> NSImage? {
        guard let bundleID = item.sourceBundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func formatCopiedDate(_ date: Date) -> String {
        let calendar = Calendar.current
        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short

        if calendar.isDateInToday(date) {
            return "今天 \(timeFormatter.string(from: date))"
        } else if calendar.isDateInYesterday(date) {
            return "昨天 \(timeFormatter.string(from: date))"
        } else {
            let full = DateFormatter()
            full.dateStyle = .medium
            full.timeStyle = .short
            return full.string(from: date)
        }
    }

    private func moveSelection(_ delta: Int) {
        let ordered = displayedItems
        guard !ordered.isEmpty else { return }
        guard let currentID = selectedItemID,
              let idx = ordered.firstIndex(where: { $0.id == currentID }) else {
            selectedItemID = ordered.first?.id
            return
        }
        let next = max(0, min(ordered.count - 1, idx + delta))
        selectedItemID = ordered[next].id
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .clipboard else { return event }
            if let tv = (event.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView, tv.hasMarkedText() {
                return event
            }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            if mods.contains(.command) {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "k":
                    showActionsPopover.toggle()
                    return nil
                case "p":
                    if let item = selectedItem { togglePin(item) }
                    return nil
                default:
                    if Int(event.keyCode) == 51, let item = selectedItem { // ⌘Backspace
                        deleteItem(item)
                        return nil
                    }
                }
            }

            switch Int(event.keyCode) {
            case 125: // Down
                moveSelection(1)
                return nil
            case 126: // Up
                moveSelection(-1)
                return nil
            case 36, 76: // Return
                if !showActionsPopover, let item = selectedItem {
                    pasteItem(item)
                    return nil
                }
            case 53: // Escape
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

private struct ClipboardRowView: View {
    let item: ClipboardItem
    let store: ClipboardStore
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            rowIcon
                .frame(width: 20, height: 20)

            Text(item.title)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var rowIcon: some View {
        if item.contentType == .image,
           let url = store.imageURL(for: item),
           let thumb = store.thumbnailCache.thumbnail(forKey: item.contentHash, imageURL: url, maxDimension: 40) {
            Image(nsImage: thumb)
                .resizable()
                .scaledToFill()
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            Image(systemName: item.contentType.symbolName)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }
}
