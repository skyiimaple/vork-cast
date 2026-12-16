import Foundation

public struct InstalledApp: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var bundleID: String
    public var version: String
    public var appURL: URL
    public var sizeBytes: Int64

    public init(
        name: String,
        bundleID: String,
        version: String = "",
        appURL: URL,
        sizeBytes: Int64 = 0
    ) {
        self.id = appURL.path
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.appURL = appURL
        self.sizeBytes = sizeBytes
    }
}

public enum LeftoverKind: String, Codable, CaseIterable, Sendable {
    case appBundle = "应用程序"
    case runningProcess = "运行中进程"
    case launchDaemon = "LaunchDaemon（系统服务）"
    case launchAgent = "LaunchAgent（自启代理）"
    case privilegedHelper = "PrivilegedHelper（特权组件）"
    case appSupport = "应用支持数据"
    case cache = "缓存"
    case preferences = "偏好设置"
    case webkit = "WebKit 数据"
    case container = "容器目录"
    case logs = "日志"
    case runtimeFile = "运行时/锁文件"
    case installerArchive = "安装包残余"
}

public enum MatchConfidence: String, Codable, Comparable, Sendable {
    case high
    case medium
    case low

    public var displayName: String {
        switch self {
        case .high: return "高置信"
        case .medium: return "中置信"
        case .low: return "低置信"
        }
    }

    public static func < (lhs: MatchConfidence, rhs: MatchConfidence) -> Bool {
        let rank: (MatchConfidence) -> Int = {
            switch $0 {
            case .low: return 0
            case .medium: return 1
            case .high: return 2
            }
        }
        return rank(lhs) < rank(rhs)
    }
}

public struct LeftoverItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var kind: LeftoverKind
    public var path: String
    public var label: String
    public var pid: Int32?
    public var requiresAdmin: Bool
    public var confidence: MatchConfidence
    public var reason: String
    public var sizeBytes: Int64
    public var isSelected: Bool

    public init(
        kind: LeftoverKind,
        path: String,
        label: String,
        pid: Int32? = nil,
        requiresAdmin: Bool = false,
        confidence: MatchConfidence,
        reason: String,
        sizeBytes: Int64 = 0,
        isSelected: Bool? = nil
    ) {
        self.id = "\(kind.rawValue)|\(path)|\(pid ?? 0)"
        self.kind = kind
        self.path = path
        self.label = label
        self.pid = pid
        self.requiresAdmin = requiresAdmin
        self.confidence = confidence
        self.reason = reason
        self.sizeBytes = sizeBytes
        self.isSelected = isSelected ?? (confidence != .low)
    }
}

public struct OrphanGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public var inferredName: String
    public var inferredBundleID: String
    public var items: [LeftoverItem]
    public var totalSizeBytes: Int64

    public init(inferredName: String, inferredBundleID: String, items: [LeftoverItem]) {
        self.id = inferredBundleID.isEmpty ? inferredName : inferredBundleID
        self.inferredName = inferredName
        self.inferredBundleID = inferredBundleID
        self.items = items
        self.totalSizeBytes = items.reduce(0) { $0 + $1.sizeBytes }
    }
}

public struct UninstallResult: Equatable, Sendable {
    public var removedCount: Int
    public var freedBytes: Int64
    public var failedItems: [(path: String, error: String)]
    public var cancelledByUser: Bool

    public init(
        removedCount: Int,
        freedBytes: Int64,
        failedItems: [(path: String, error: String)] = [],
        cancelledByUser: Bool = false
    ) {
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.failedItems = failedItems
        self.cancelledByUser = cancelledByUser
    }

    public static func == (lhs: UninstallResult, rhs: UninstallResult) -> Bool {
        lhs.removedCount == rhs.removedCount
            && lhs.freedBytes == rhs.freedBytes
            && lhs.cancelledByUser == rhs.cancelledByUser
            && lhs.failedItems.map(\.path) == rhs.failedItems.map(\.path)
    }
}
