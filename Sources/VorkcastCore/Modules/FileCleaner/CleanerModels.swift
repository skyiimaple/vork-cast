import Foundation

public enum CleanerSafetyLevel: String, Codable, CaseIterable, Sendable {
    case safe
    case moderate
    case review

    public var displayName: String {
        switch self {
        case .safe: return "安全"
        case .moderate: return "中等"
        case .review: return "需核查"
        }
    }
}

public enum CleanerCategory: String, Codable, CaseIterable, Sendable {
    case developer = "开发缓存"
    case system = "应用与系统缓存"
    case logs = "日志文件"
    case installers = "安装包与压缩包"
    case custom = "自定义目录"
}

public struct CleanerTarget: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var category: CleanerCategory
    public var path: String
    public var safetyLevel: CleanerSafetyLevel
    public var description: String
    public var sizeBytes: Int64
    public var fileCount: Int
    public var exists: Bool
    public var isSelected: Bool
    public var trashInsteadOfDelete: Bool
    public var deleteContentsOnly: Bool
    public var isInstallerArchiveScan: Bool

    public init(
        id: String,
        name: String,
        category: CleanerCategory,
        path: String,
        safetyLevel: CleanerSafetyLevel,
        description: String,
        sizeBytes: Int64 = 0,
        fileCount: Int = 0,
        exists: Bool = false,
        isSelected: Bool = false,
        trashInsteadOfDelete: Bool = false,
        deleteContentsOnly: Bool = true,
        isInstallerArchiveScan: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.path = path
        self.safetyLevel = safetyLevel
        self.description = description
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.exists = exists
        self.isSelected = isSelected
        self.trashInsteadOfDelete = trashInsteadOfDelete
        self.deleteContentsOnly = deleteContentsOnly
        self.isInstallerArchiveScan = isInstallerArchiveScan
    }
}

public struct CleanupReport: Equatable, Sendable {
    public var freedBytes: Int64
    public var deletedCount: Int
    public var failedPaths: [String]

    public init(freedBytes: Int64, deletedCount: Int, failedPaths: [String]) {
        self.freedBytes = freedBytes
        self.deletedCount = deletedCount
        self.failedPaths = failedPaths
    }
}
