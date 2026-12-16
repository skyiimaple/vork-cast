import Foundation

/// Lightweight zero-dependency OpenAI-compatible SSE streaming client using URLSession.
public enum OpenAISSEClient {
    public static func parseSSEDataLine(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload.isEmpty || payload == "[DONE]" {
            return nil
        }

        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }

        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String {
            return content
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }
        return nil
    }

    public static func completionsEndpoint(baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else { return nil }
        let cleanPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanPath.hasSuffix("chat/completions") {
            // keep as-is
        } else if cleanPath.hasSuffix("v1") {
            components.path = "/\(cleanPath)/chat/completions"
        } else if cleanPath.isEmpty {
            components.path = "/v1/chat/completions"
        } else {
            components.path = "/\(cleanPath)/v1/chat/completions"
        }
        return components.url
    }

    public static func probeHealth(baseURL: String, apiKey: String) async -> AgentHealthStatus {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URL(string: trimmed) else {
            return AgentHealthStatus(isAvailable: false, resolvedTarget: trimmed, detail: "URL 无效")
        }
        let modelsURL = base.appendingPathComponent("v1/models")
        var request = URLRequest(url: modelsURL)
        request.timeoutInterval = 3.0
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, (200..<500).contains(http.statusCode) {
                return AgentHealthStatus(
                    isAvailable: http.statusCode < 400,
                    resolvedTarget: trimmed,
                    detail: http.statusCode < 400 ? "HTTP 网关就绪" : "HTTP \(http.statusCode)"
                )
            }
            return AgentHealthStatus(isAvailable: false, resolvedTarget: trimmed, detail: "响应异常")
        } catch {
            return AgentHealthStatus(isAvailable: false, resolvedTarget: trimmed, detail: "网关未启动")
        }
    }

    public static func streamChat(
        baseURL: String,
        apiKey: String,
        model: String = "default",
        messages: [(role: String, content: String)],
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        guard let url = completionsEndpoint(baseURL: baseURL) else {
            throw AgentError.invalidURL(baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let payload: [String: Any] = [
            "model": model,
            "stream": true,
            "messages": messages.map { ["role": $0.role, "content": $0.content] }
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = ""
            for try await line in bytes.lines {
                body += line + "\n"
                if body.count > 1000 { break }
            }
            throw AgentError.httpError(http.statusCode, body.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var accumulated = ""
        for try await line in bytes.lines {
            if Task.isCancelled { throw AgentError.cancelled }
            if let chunk = parseSSEDataLine(line) {
                accumulated += chunk
                onChunk(chunk)
            }
        }
        return accumulated
    }
}
