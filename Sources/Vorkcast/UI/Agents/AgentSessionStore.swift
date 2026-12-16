import Foundation
import VorkcastCore

/// Manages persistent chat transcripts, health checks, and streaming requests for Hermes & Pi agents.
@MainActor
public final class AgentSessionStore: ObservableObject {
    private let settings: SettingsStore

    @Published public var selectedAgent: AgentKind
    @Published public var messagesByAgent: [AgentKind: [AgentMessage]]
    @Published public var sessionIDByAgent: [AgentKind: String]
    @Published public var workingDirectory: String = ""
    @Published public var healthByAgent: [AgentKind: AgentHealthStatus] = [:]
    @Published public var isCheckingHealth: Bool = false
    @Published public var isStreaming: Bool = false
    @Published public var draftPrompt: String = ""

    private var activeProvider: (any AgentProvider)?
    private var activeTask: Task<Void, Never>?

    public init(settings: SettingsStore) {
        self.settings = settings
        self.selectedAgent = settings.defaultAgent
        self.messagesByAgent = [.hermes: [], .pi: []]
        self.sessionIDByAgent = [:]
    }

    public var currentMessages: [AgentMessage] {
        messagesByAgent[selectedAgent] ?? []
    }

    public var currentHealth: AgentHealthStatus? {
        healthByAgent[selectedAgent]
    }

    public func makeProvider(for kind: AgentKind) -> any AgentProvider {
        switch kind {
        case .hermes:
            return HermesAgentProvider(
                configuredBinaryPath: settings.hermesBinaryPath,
                transport: settings.hermesTransport,
                gatewayURL: settings.hermesGatewayURL,
                apiKey: settings.hermesAPIKey
            )
        case .pi:
            return PiAgentProvider(
                configuredBinaryPath: settings.piBinaryPath,
                transport: settings.piTransport,
                gatewayURL: settings.piGatewayURL,
                apiKey: settings.piAPIKey
            )
        }
    }

    public func checkHealth(for kind: AgentKind? = nil) {
        let targets = kind.map { [$0] } ?? AgentKind.allCases
        isCheckingHealth = true
        Task { [weak self] in
            guard let self else { return }
            for agent in targets {
                let provider = self.makeProvider(for: agent)
                let status = await provider.checkHealth()
                self.healthByAgent[agent] = status
            }
            self.isCheckingHealth = false
        }
    }

    public func send(_ rawPrompt: String? = nil) {
        let sourceIsDraft = (rawPrompt == nil)
        let prompt = (rawPrompt ?? draftPrompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isStreaming else { return }

        if sourceIsDraft {
            draftPrompt = ""
        }

        let agent = selectedAgent
        let priorHistory = messagesByAgent[agent] ?? []
        let sessionID = sessionIDByAgent[agent]

        let userMessage = AgentMessage(role: .user, content: prompt)
        let assistantID = UUID()
        let assistantPlaceholder = AgentMessage(id: assistantID, role: .assistant, content: "", isStreaming: true)

        var list = priorHistory
        list.append(userMessage)
        list.append(assistantPlaceholder)
        messagesByAgent[agent] = list

        let cwd = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let workingDirArg = cwd.isEmpty ? nil : cwd

        let provider = makeProvider(for: agent)
        activeProvider = provider
        isStreaming = true

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let finalResponse = try await provider.send(
                    prompt: prompt,
                    history: priorHistory,
                    sessionID: sessionID,
                    workingDirectory: workingDirArg
                ) { chunk in
                    Task { @MainActor [weak self] in
                        self?.appendChunk(chunk, to: assistantID, agent: agent)
                    }
                }
                self.finishStreamingSuccess(finalResponse: finalResponse, assistantID: assistantID, agent: agent)
            } catch is CancellationError {
                self.finishStreamingCancelled(assistantID: assistantID, agent: agent)
            } catch let error as AgentError {
                if case .cancelled = error {
                    self.finishStreamingCancelled(assistantID: assistantID, agent: agent)
                } else {
                    self.finishStreamingFailure(message: error.localizedDescription, assistantID: assistantID, agent: agent)
                }
            } catch {
                self.finishStreamingFailure(message: error.localizedDescription, assistantID: assistantID, agent: agent)
            }
        }
    }

    public func cancelActiveRequest() {
        activeProvider?.cancel()
        activeTask?.cancel()
        activeProvider = nil
        activeTask = nil
        isStreaming = false

        for agent in AgentKind.allCases {
            guard var list = messagesByAgent[agent] else { continue }
            var changed = false
            for idx in list.indices where list[idx].isStreaming {
                list[idx].isStreaming = false
                if list[idx].content.isEmpty {
                    list[idx].content = "[已取消]"
                }
                changed = true
            }
            if changed {
                messagesByAgent[agent] = list
            }
        }
    }

    public func resetSession() {
        cancelActiveRequest()
        messagesByAgent[selectedAgent] = []
        sessionIDByAgent[selectedAgent] = nil
    }

    public func startReview(prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if isStreaming {
            selectedAgent = settings.defaultAgent
            draftPrompt = trimmed
            return
        }

        selectedAgent = settings.defaultAgent
        send(trimmed)
    }

    // MARK: - Private

    private func appendChunk(_ chunk: String, to assistantID: UUID, agent: AgentKind) {
        guard !chunk.isEmpty, var list = messagesByAgent[agent],
              let idx = list.firstIndex(where: { $0.id == assistantID }) else { return }
        list[idx].content += chunk
        messagesByAgent[agent] = list
    }

    private func finishStreamingSuccess(finalResponse: String, assistantID: UUID, agent: AgentKind) {
        if var list = messagesByAgent[agent],
           let idx = list.firstIndex(where: { $0.id == assistantID }) {
            if list[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !finalResponse.isEmpty {
                list[idx].content = finalResponse
            }
            list[idx].isStreaming = false
            messagesByAgent[agent] = list
        }
        activeProvider = nil
        activeTask = nil
        isStreaming = false
    }

    private func finishStreamingCancelled(assistantID: UUID, agent: AgentKind) {
        if var list = messagesByAgent[agent],
           let idx = list.firstIndex(where: { $0.id == assistantID }) {
            if list[idx].content.isEmpty {
                list[idx].content = "[已取消]"
            } else {
                list[idx].content += "\n\n[已取消]"
            }
            list[idx].isStreaming = false
            messagesByAgent[agent] = list
        }
        activeProvider = nil
        activeTask = nil
        isStreaming = false
    }

    private func finishStreamingFailure(message: String, assistantID: UUID, agent: AgentKind) {
        if var list = messagesByAgent[agent],
           let idx = list.firstIndex(where: { $0.id == assistantID }) {
            if list[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                list[idx].role = .system
                list[idx].content = "调用失败：\(message)"
            } else {
                list[idx].content += "\n\n[错误] \(message)"
            }
            list[idx].isStreaming = false
            messagesByAgent[agent] = list
        }
        activeProvider = nil
        activeTask = nil
        isStreaming = false
    }
}
