import Foundation

/// Connects to Pi Agent via local CLI (`pi --print ...`) or OpenAI-compatible HTTP gateway.
public final class PiAgentProvider: AgentProvider, @unchecked Sendable {
    public let kind: AgentKind = .pi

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
        sessionID: String? = nil
    ) -> [String] {
        var args = ["--print"]
        if let sessionID, !sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--session-id", sessionID])
        } else {
            args.append("--no-session")
        }
        args.append(prompt)
        return args
    }

    public func checkHealth() async -> AgentHealthStatus {
        switch transport {
        case .cli:
            if let resolved = ExecutableResolver.resolve(binary: "pi", configuredPath: configuredBinaryPath) {
                return AgentHealthStatus(isAvailable: true, resolvedTarget: resolved, detail: "CLI 就绪")
            }
            return AgentHealthStatus(isAvailable: false, resolvedTarget: "pi", detail: "未找到可执行文件")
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
            guard let bin = ExecutableResolver.resolve(binary: "pi", configuredPath: configuredBinaryPath) else {
                throw AgentError.binaryNotFound("pi")
            }
            let contextualPrompt = Self.formatPromptWithHistory(prompt: prompt, history: history, hasSession: sessionID != nil)
            let args = Self.buildCLIArguments(prompt: contextualPrompt, sessionID: sessionID)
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
                model: "pi-agent",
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
