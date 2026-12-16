import Foundation

/// Connects to Hermes Agent via local CLI (`hermes chat -Q -q ...`) or OpenAI-compatible HTTP gateway.
public final class HermesAgentProvider: AgentProvider, @unchecked Sendable {
    public let kind: AgentKind = .hermes

    private let configuredBinaryPath: String
    private let transport: AgentTransportMode
    private let gatewayURL: String
    private let apiKey: String
    private let runner = CLIProcessRunner()

    public init(
        configuredBinaryPath: String,
        transport: AgentTransportMode,
        gatewayURL: String,
        apiKey: String
    ) {
        self.configuredBinaryPath = configuredBinaryPath
        self.transport = transport
        self.gatewayURL = gatewayURL
        self.apiKey = apiKey
    }

    public static func buildCLIArguments(
        prompt: String,
        sessionID: String? = nil,
        workingDirectory: String? = nil
    ) -> [String] {
        var args = ["chat", "-Q", "-q", prompt]
        if let sessionID, !sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--resume", sessionID])
        }
        if let workingDirectory, !workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--in", workingDirectory])
        }
        return args
    }

    public func checkHealth() async -> AgentHealthStatus {
        switch transport {
        case .cli:
            if let resolved = ExecutableResolver.resolve(binary: "hermes", configuredPath: configuredBinaryPath) {
                return AgentHealthStatus(isAvailable: true, resolvedTarget: resolved, detail: "CLI 就绪")
            }
            return AgentHealthStatus(isAvailable: false, resolvedTarget: "hermes", detail: "未找到可执行文件")
        case .httpOpenAI:
            return await OpenAISSEClient.probeHealth(baseURL: gatewayURL, apiKey: apiKey)
        }
    }

    public func send(
        prompt: String,
        history: [AgentMessage],
        sessionID: String?,
        workingDirectory: String?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        switch transport {
        case .cli:
            guard let bin = ExecutableResolver.resolve(binary: "hermes", configuredPath: configuredBinaryPath) else {
                throw AgentError.binaryNotFound("hermes")
            }
            let contextualPrompt = Self.formatPromptWithHistory(prompt: prompt, history: history, hasSession: sessionID != nil)
            let args = Self.buildCLIArguments(
                prompt: contextualPrompt,
                sessionID: sessionID,
                workingDirectory: workingDirectory
            )
            return try await runner.runStreaming(
                executablePath: bin,
                arguments: args,
                workingDirectory: workingDirectory,
                onChunk: onChunk
            )

        case .httpOpenAI:
            var messages = history
                .filter { $0.role != .system }
                .suffix(12)
                .map { ($0.role.rawValue, $0.content) }
            messages.append(("user", prompt))
            return try await OpenAISSEClient.streamChat(
                baseURL: gatewayURL,
                apiKey: apiKey,
                model: "hermes-agent",
                messages: messages,
                onChunk: onChunk
            )
        }
    }

    public func cancel() {
        runner.cancel()
    }

    private static func formatPromptWithHistory(prompt: String, history: [AgentMessage], hasSession: Bool) -> String {
        guard !hasSession else { return prompt }
        let prior = history.filter { $0.role == .user || $0.role == .assistant }.suffix(6)
        guard !prior.isEmpty else { return prompt }
        let transcript = prior.map { msg in
            let prefix = msg.role == .user ? "User" : "Assistant"
            return "\(prefix): \(msg.content)"
        }.joined(separator: "\n\n")
        return "Previous conversation context:\n\(transcript)\n\nCurrent request:\n\(prompt)"
    }
}
