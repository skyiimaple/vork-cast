import AppKit
import SwiftUI
import VorkcastCore

struct NotesView: View {
    @ObservedObject var router: AppRouter
    let notesStore: NotesStore
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void
    let onDismiss: () -> Void
    var onPreviewFile: ((URL) -> Void)? = nil

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var notes: [NoteItem] = []
    @State private var selectedNoteID: String?
    @State private var draftTitle: String = ""
    @State private var draftBody: String = ""
    @State private var pendingSaveTask: Task<Void, Never>?
    @State private var showActionsPopover: Bool = false
    @State private var keyMonitor: Any?

    private var filteredNotes: [NoteItem] {
        notesStore.search(query: query, in: notes)
    }

    private var selectedNote: NoteItem? {
        if let selectedNoteID, let found = notes.first(where: { $0.id == selectedNoteID }) {
            return found
        }
        return filteredNotes.first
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
            reloadNotes(selectFirstIfNeeded: true)
            isSearchFocused = true
            installKeyMonitor()
        }
        .onDisappear {
            flushPendingSave()
            removeKeyMonitor()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            if isInFloatingPanel {
                Button(action: {
                    flushPendingSave()
                    onBack()
                }) {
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

            TextField("搜索笔记…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isSearchFocused)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Button {
                createNewNote()
            } label: {
                Label("新建笔记", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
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
            let leftWidth = max(220, min(280, geo.size.width * 0.35))
            HStack(spacing: 0) {
                notesList
                    .frame(width: leftWidth)

                Divider()

                editorArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var notesList: some View {
        Group {
            if filteredNotes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "note.text")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text(notes.isEmpty ? "暂无笔记" : "没有匹配的笔记")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Button("新建笔记") {
                        createNewNote()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filteredNotes) { note in
                            noteRow(note)
                                .onTapGesture {
                                    selectNote(note)
                                }
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func noteRow(_ note: NoteItem) -> some View {
        let isSelected = selectedNote?.id == note.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
                Text(note.title.isEmpty ? "未命名笔记" : note.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer()
            }

            Text(note.previewSnippet)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(note.updatedAt, style: .relative)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var editorArea: some View {
        if let note = selectedNote {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("笔记标题", text: $draftTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16, weight: .semibold))
                        .onChange(of: draftTitle) { _, _ in
                            scheduleAutosave(for: note.id)
                        }
                    if let onPreviewFile {
                        Button {
                            flushPendingSave()
                            onPreviewFile(note.fileURL)
                        } label: {
                            Label("预览", systemImage: "eye")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("在独立查看器中渲染预览 Markdown")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

                Divider()
                    .padding(.horizontal, 14)

                MarkdownTextView(text: $draftBody) {
                    flushPendingSave()
                }
                .onChange(of: draftBody) { _, _ in
                    scheduleAutosave(for: note.id)
                }

                Divider()

                HStack {
                    Text(note.fileURL.lastPathComponent)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer()
                    let words = draftBody.split { $0.isWhitespace || $0.isNewline }.count
                    Text("\(draftBody.count) 字符 · \(words) 词")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text("选择或新建一篇 Markdown 笔记")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Button("新建笔记 (⌘N)") {
                    createNewNote()
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.orange.opacity(0.9))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "note.text")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("快速笔记")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                createNewNote()
            } label: {
                HStack(spacing: 4) {
                    Text("新建笔记")
                        .font(.system(size: 12, weight: .medium))
                    KeyCapView("⌘")
                    KeyCapView("N")
                }
            }
            .buttonStyle(.plain)

            if let note = selectedNote {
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
                    actionsMenu(for: note)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func actionsMenu(for note: NoteItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let onPreviewFile {
                actionMenuButton("渲染预览 Markdown") {
                    showActionsPopover = false
                    flushPendingSave()
                    onPreviewFile(note.fileURL)
                }
            }
            actionMenuButton(note.isPinned ? "取消置顶" : "置顶笔记") {
                showActionsPopover = false
                togglePin(note)
            }
            actionMenuButton("复制 Markdown") {
                showActionsPopover = false
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("# \(draftTitle)\n\n\(draftBody)", forType: .string)
                router.showToast("已复制 Markdown")
            }
            actionMenuButton("在访达中显示") {
                showActionsPopover = false
                flushPendingSave()
                NSWorkspace.shared.activateFileViewerSelecting([note.fileURL])
            }
            Divider().padding(.vertical, 3)
            actionMenuButton("删除笔记", destructive: true) {
                showActionsPopover = false
                deleteNote(note)
            }
        }
        .padding(6)
        .frame(width: 190)
    }

    private func actionMenuButton(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Persistence & Key Monitor

    private func reloadNotes(selectFirstIfNeeded: Bool) {
        notes = notesStore.loadAll()
        if let id = selectedNoteID, let match = notes.first(where: { $0.id == id }) {
            draftTitle = match.title
            draftBody = match.body
        } else if selectFirstIfNeeded, let first = notes.first {
            selectedNoteID = first.id
            draftTitle = first.title
            draftBody = first.body
        } else {
            selectedNoteID = nil
            draftTitle = ""
            draftBody = ""
        }
    }

    private func selectNote(_ note: NoteItem) {
        flushPendingSave()
        selectedNoteID = note.id
        draftTitle = note.title
        draftBody = note.body
    }

    private func createNewNote() {
        flushPendingSave()
        let count = notes.count + 1
        if let created = try? notesStore.createNote(title: "快速笔记 \(count)", body: "") {
            notes = notesStore.loadAll()
            selectedNoteID = created.id
            draftTitle = created.title
            draftBody = created.body
        }
    }

    private func scheduleAutosave(for noteID: String) {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            saveCurrentDraft(expectedNoteID: noteID)
        }
    }

    private func flushPendingSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        if let id = selectedNoteID {
            saveCurrentDraft(expectedNoteID: id)
        }
    }

    private func saveCurrentDraft(expectedNoteID: String) {
        guard var current = notes.first(where: { $0.id == expectedNoteID }) else { return }
        let normalizedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "未命名笔记"
            : draftTitle
        guard current.title != normalizedTitle || current.body != draftBody else { return }
        current.title = normalizedTitle
        current.body = draftBody
        if let saved = try? notesStore.save(current) {
            notes = notesStore.loadAll()
            selectedNoteID = saved.id
        }
    }

    private func togglePin(_ note: NoteItem) {
        flushPendingSave()
        if let updated = try? notesStore.togglePin(note) {
            notes = notesStore.loadAll()
            selectedNoteID = updated.id
        }
    }

    private func deleteNote(_ note: NoteItem) {
        pendingSaveTask?.cancel()
        try? notesStore.delete(note)
        selectedNoteID = nil
        reloadNotes(selectFirstIfNeeded: true)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .notes else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            if mods.contains(.command) {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "n":
                    createNewNote()
                    return nil
                case "k":
                    if selectedNote != nil {
                        showActionsPopover.toggle()
                        return nil
                    }
                default:
                    break
                }
            }

            if Int(event.keyCode) == 53 { // Escape
                if showActionsPopover {
                    showActionsPopover = false
                    return nil
                } else if isInFloatingPanel {
                    flushPendingSave()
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
