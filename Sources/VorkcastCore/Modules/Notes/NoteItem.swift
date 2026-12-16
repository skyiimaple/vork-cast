import Foundation

public struct NoteItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var body: String
    public var isPinned: Bool
    public var updatedAt: Date
    public var fileURL: URL

    public init(
        id: String,
        title: String,
        body: String,
        isPinned: Bool = false,
        updatedAt: Date = Date(),
        fileURL: URL
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.isPinned = isPinned
        self.updatedAt = updatedAt
        self.fileURL = fileURL
    }

    public var previewSnippet: String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "空笔记" }
        let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return firstLine.count > 90 ? String(firstLine.prefix(90)) + "…" : firstLine
    }

    public var characterCount: Int {
        body.count
    }

    public var wordCount: Int {
        body.split { $0.isWhitespace || $0.isNewline }.count
    }
}
