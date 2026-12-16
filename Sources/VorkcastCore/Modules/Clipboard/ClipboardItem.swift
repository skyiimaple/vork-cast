import Foundation

public enum ClipboardContentType: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case link
    case file

    public var displayName: String {
        switch self {
        case .text: return "文本"
        case .image: return "图片"
        case .link: return "链接"
        case .file: return "文件"
        }
    }

    public var symbolName: String {
        switch self {
        case .text: return "doc.text"
        case .image: return "photo"
        case .link: return "link"
        case .file: return "doc"
        }
    }
}

public enum ClipboardDateSection: String, CaseIterable, Sendable {
    case pinned = "置顶"
    case today = "今天"
    case yesterday = "昨天"
    case thisWeek = "本周"
    case earlier = "更早"
}

public struct ClipboardItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int64
    public var contentType: ClipboardContentType
    public var title: String
    public var textContent: String?
    public var contentHash: String
    public var imageFileName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?
    public var filePaths: [String]
    public var sourceAppName: String?
    public var sourceBundleID: String?
    public var characterCount: Int
    public var wordCount: Int
    public var byteSize: Int
    public var isPinned: Bool
    public var copiedAt: Date

    public init(
        id: Int64,
        contentType: ClipboardContentType,
        title: String,
        textContent: String? = nil,
        contentHash: String,
        imageFileName: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        filePaths: [String] = [],
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        characterCount: Int = 0,
        wordCount: Int = 0,
        byteSize: Int = 0,
        isPinned: Bool = false,
        copiedAt: Date = Date()
    ) {
        self.id = id
        self.contentType = contentType
        self.title = title
        self.textContent = textContent
        self.contentHash = contentHash
        self.imageFileName = imageFileName
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.filePaths = filePaths
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.characterCount = characterCount
        self.wordCount = wordCount
        self.byteSize = byteSize
        self.isPinned = isPinned
        self.copiedAt = copiedAt
    }

    public var formattedTypeDescription: String {
        switch contentType {
        case .image:
            if let w = imageWidth, let h = imageHeight {
                return "图片 (\(w)×\(h))"
            }
            return "图片"
        case .text:
            return "文本"
        case .link:
            return "链接"
        case .file:
            return filePaths.count > 1 ? "文件 (\(filePaths.count) 个)" : "文件"
        }
    }

    public static func grouped(
        _ items: [ClipboardItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [(section: ClipboardDateSection, items: [ClipboardItem])] {
        var buckets: [ClipboardDateSection: [ClipboardItem]] = [:]
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOfWeek = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday

        for item in items {
            let section: ClipboardDateSection
            if item.isPinned {
                section = .pinned
            } else if item.copiedAt >= startOfToday {
                section = .today
            } else if item.copiedAt >= startOfYesterday {
                section = .yesterday
            } else if item.copiedAt >= startOfWeek {
                section = .thisWeek
            } else {
                section = .earlier
            }
            buckets[section, default: []].append(item)
        }

        return ClipboardDateSection.allCases.compactMap { section in
            guard let list = buckets[section], !list.isEmpty else { return nil }
            return (section: section, items: list)
        }
    }
}
