import Foundation

public enum AgentMessageRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

public struct AgentMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var role: AgentMessageRole
    public var content: String
    public var timestamp: Date
    public var isStreaming: Bool

    public init(
        id: UUID = UUID(),
        role: AgentMessageRole,
        content: String,
        timestamp: Date = Date(),
        isStreaming: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.isStreaming = isStreaming
    }
}

public struct AgentHealthStatus: Equatable, Sendable {
    public var isAvailable: Bool
    public var resolvedTarget: String
    public var detail: String

    public init(isAvailable: Bool, resolvedTarget: String, detail: String) {
        self.isAvailable = isAvailable
        self.resolvedTarget = resolvedTarget
        self.detail = detail
    }
}

public enum AgentError: Error, LocalizedError {
    case binaryNotFound(String)
    case invalidURL(String)
    case httpError(Int, String)
    case processFailed(Int32, String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let name):
            return "未在 PATH 或配置路径中找到 '\(name)' 可执行文件。"
        case .invalidURL(let url):
            return "无效的网关地址: \(url)"
        case .httpError(let code, let body):
            return "HTTP \(code): \(body)"
        case .processFailed(let code, let message):
            return "进程异常退出 (代码 \(code)): \(message)"
        case .cancelled:
            return "请求已取消。"
        }
    }
}
