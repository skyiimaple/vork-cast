import AppKit
import SwiftUI
import VorkcastCore

struct AgentChatView: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var settings: SettingsStore
    @ObservedObject var store: AgentSessionStore
    var isInFloatingPanel: Bool = true
    let onBack: () -> Void
    let onOpenAgentSettings: () -> Void

    @State private var keyMonitor: Any?

    private var currentTransport: AgentTransportMode {
        switch store.selectedAgent {
        case .hermes: return settings.hermesTransport
        case .pi: return settings.piTransport
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if store.currentMessages.isEmpty {
                emptyState
            } else {
                messageList
            }

            Divider()
            composerArea
            Divider()
            bottomBar
        }
        .onAppear {
            if store.currentHealth == nil {
                store.checkHealth(for: store.selectedAgent)
            }
            installKeyMonitor()
        }
        .onChange(of: store.selectedAgent) { _, newAgent in
            if store.healthByAgent[newAgent] == nil {
                store.checkHealth(for: newAgent)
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
                .help("返回主菜单 (Esc)")
            }

            Picker("", selection: $store.selectedAgent) {
                ForEach(AgentKind.allCases) { kind in
                    Text(kind.shortName).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 150)
            .disabled(store.isStreaming)

            healthBadge

            Spacer()

            workingDirectoryControl

            Button("新会话") {
                store.resetSession()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.currentMessages.isEmpty && !store.isStreaming)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var healthBadge: some View {
        let status = store.currentHealth
        let color: Color = {
            guard let status else { return .secondary }
            return status.isAvailable ? .green : .orange
        }()
        let label = store.isCheckingHealth && status == nil
            ? "检测中…"
            : (status?.detail ?? "未检测")

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button {
                store.checkHealth(for: store.selectedAgent)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("刷新健康状态")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private var workingDirectoryControl: some View {
        HStack(spacing: 4) {
            Button {
                chooseWorkingDirectory()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                    Text(store.workingDirectory.isEmpty
                         ? "工作目录"
                         : URL(fileURLWithPath: store.workingDirectory).lastPathComponent)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(store.workingDirectory.isEmpty ? "选择 Agent 执行上下文目录" : store.workingDirectory)

            if !store.workingDirectory.isEmpty {
                Button {
                    store.workingDirectory = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除工作目录")
            }
        }
    }

    // MARK: - Message List & Empty State

    private var emptyState: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.purple.opacity(0.14))
                .frame(width: 52, height: 52)
                .overlay(
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.purple)
                )

            VStack(spacing: 4) {
                Text(store.selectedAgent.displayName)
                    .font(.system(size: 15, weight: .semibold))

                if let health = store.currentHealth {
                    Text("\(currentTransport.displayName) · \(health.resolvedTarget)（\(health.detail)）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(health.isAvailable ? Color.secondary : Color.orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("支持本地 CLI 与 OpenAI 兼容 HTTP 网关流式对话")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                quickPromptChip("总结当前工作目录的项目结构")
                quickPromptChip("帮我检查最近一次构建或报错原因")
            }

            if store.currentHealth?.isAvailable == false {
                Button("配置 Agent 路径或网关…", action: onOpenAgentSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .controlSize(.small)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func quickPromptChip(_ text: String) -> some View {
        Button {
            store.send(text)
        } label: {
            Text(text)
                .font(.system(size: 11.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(store.currentMessages) { msg in
                        messageRow(msg)
                            .id(msg.id)
                    }
                }
                .padding(14)
            }
            .onChange(of: store.currentMessages.count) { _, _ in
                if let lastID = store.currentMessages.last?.id {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            .onChange(of: store.currentMessages.last?.content) { _, _ in
                if let lastID = store.currentMessages.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ message: AgentMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(message.content)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.purple.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            }

        case .assistant, .system:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: message.role == .system ? "exclamationmark.triangle.fill" : "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(message.role == .system ? .orange : .purple)

                    Text(message.role == .system ? "系统提示" : store.selectedAgent.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if message.isStreaming {
                        ProgressView()
                            .controlSize(.mini)
                    }

                    Spacer()

                    if !message.content.isEmpty && !message.isStreaming {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.content, forType: .string)
                            router.showToast("已复制回复内容")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("复制内容")
                    }
                }

                Text(message.content.isEmpty && message.isStreaming ? "思考中…" : message.content)
                    .font(.system(size: 13))
                    .foregroundStyle(message.content.isEmpty && message.isStreaming ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(message.role == .system ? Color.orange.opacity(0.08) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }

    // MARK: - Composer & Bottom Bar

    private var composerArea: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if store.draftPrompt.isEmpty {
                    Text("向 \(store.selectedAgent.displayName) 提问… (⌘↩ 发送)")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $store.draftPrompt)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
            }
            .frame(height: 74)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
            )

            if store.isStreaming {
                Button {
                    store.cancelActiveRequest()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.regular)
            } else {
                Button {
                    store.send()
                } label: {
                    Label("发送", systemImage: "paperplane.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .controlSize(.regular)
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(store.draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.purple.opacity(0.9))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("Hermes & Pi 智能体")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Text(currentTransport.displayName)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: Capsule())

            Spacer()

            Button("Agent 设置") {
                onOpenAgentSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private func chooseWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择工作目录"
        if panel.runModal() == .OK, let url = panel.url {
            store.workingDirectory = url.path
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.targetsFloatingPanel(isInFloatingPanel) else { return event }
            guard !isInFloatingPanel || router.route == .agents else { return event }
            if Int(event.keyCode) == 53 && isInFloatingPanel {
                onBack()
                return nil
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
