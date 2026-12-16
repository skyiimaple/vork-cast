import Foundation

public enum PackageManagerKind: String, Codable, CaseIterable, Sendable {
    case pnpm
    case yarn
    case bun
    case npm

    public var displayName: String { rawValue }

    public var runPrefix: String {
        switch self {
        case .pnpm: return "pnpm run"
        case .yarn: return "yarn"
        case .bun: return "bun run"
        case .npm: return "npm run"
        }
    }

    public func commandLine(for scriptName: String) -> String {
        let escaped = scriptName.replacingOccurrences(of: "'", with: "'\\''")
        return "\(runPrefix) '\(escaped)'"
    }
}

public struct PackageScript: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let command: String

    public init(name: String, command: String) {
        self.id = name
        self.name = name
        self.command = command
    }
}

public struct PackageProject: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String?
    public let description: String?
    public let directoryPath: String
    public let packageJSONPath: String
    public let packageManager: PackageManagerKind
    public let scripts: [PackageScript]
    public let lastModified: Date

    public init(
        name: String,
        version: String? = nil,
        description: String? = nil,
        directoryPath: String,
        packageJSONPath: String,
        packageManager: PackageManagerKind,
        scripts: [PackageScript],
        lastModified: Date = Date()
    ) {
        self.id = packageJSONPath
        self.name = name
        self.version = version
        self.description = description
        self.directoryPath = directoryPath
        self.packageJSONPath = packageJSONPath
        self.packageManager = packageManager
        self.scripts = scripts
        self.lastModified = lastModified
    }
}
