import Foundation

/// Local-first Markdown notes store with YAML frontmatter and plain .md compatibility.
public final class NotesStore: @unchecked Sendable {
    public private(set) var directoryURL: URL

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let fallbackISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    public init(directoryURL: URL) throws {
        self.directoryURL = directoryURL
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    public func updateDirectory(_ newURL: URL) throws {
        try FileManager.default.createDirectory(at: newURL, withIntermediateDirectories: true)
        self.directoryURL = newURL
    }

    public func loadAll() -> [NoteItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let mdFiles = urls.filter { $0.pathExtension.lowercased() == "md" }
        let notes = mdFiles.compactMap { parseNote(at: $0) }
        return notes.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    @discardableResult
    public func createNote(title: String = "未命名笔记", body: String = "") throws -> NoteItem {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let fileName = makeUniqueFileName(baseTitle: title, id: id)
        let fileURL = directoryURL.appendingPathComponent(fileName, isDirectory: false)
        let note = NoteItem(
            id: id,
            title: title,
            body: body,
            isPinned: false,
            updatedAt: Date(),
            fileURL: fileURL
        )
        return try save(note, preserveTimestamp: true)
    }

    @discardableResult
    public func save(_ note: NoteItem, preserveTimestamp: Bool = false) throws -> NoteItem {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var updated = note
        if !preserveTimestamp {
            updated.updatedAt = Date()
        }
        let serialized = serialize(updated)
        try serialized.write(to: updated.fileURL, atomically: true, encoding: .utf8)
        return updated
    }

    @discardableResult
    public func togglePin(_ note: NoteItem) throws -> NoteItem {
        var updated = note
        updated.isPinned.toggle()
        return try save(updated)
    }

    public func delete(_ note: NoteItem) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: note.fileURL.path) else { return }
        do {
            try fm.trashItem(at: note.fileURL, resultingItemURL: nil)
        } catch {
            try fm.removeItem(at: note.fileURL)
        }
    }

    public func search(query: String, in notes: [NoteItem]) -> [NoteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return notes }
        return notes.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.body.localizedCaseInsensitiveContains(trimmed)
        }
    }

    // MARK: - Serialization & Parsing

    private func serialize(_ note: NoteItem) -> String {
        let escapedTitle = note.title
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        let dateStr = Self.isoFormatter.string(from: note.updatedAt)
        return """
            ---
            id: \(note.id)
            title: "\(escapedTitle)"
            pinned: \(note.isPinned ? "true" : "false")
            updatedAt: \(dateStr)
            ---

            \(note.body)
            """
    }

    private func parseNote(at url: URL) -> NoteItem? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()

        if let parsed = parseFrontmatter(raw: raw, fileURL: url, fallbackDate: modDate) {
            return parsed
        }

        // Graceful fallback for plain .md files without YAML frontmatter.
        let inferredTitle = inferTitle(fromBody: raw, fallbackURL: url)
        return NoteItem(
            id: url.lastPathComponent,
            title: inferredTitle,
            body: raw,
            isPinned: false,
            updatedAt: modDate,
            fileURL: url
        )
    }

    private func parseFrontmatter(raw: String, fileURL: URL, fallbackDate: Date) -> NoteItem? {
        let lines = raw.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return nil
        }

        var closingIndex: Int?
        for idx in 1..<lines.count {
            if lines[idx].trimmingCharacters(in: .whitespaces) == "---" {
                closingIndex = idx
                break
            }
        }
        guard let endIdx = closingIndex else { return nil }

        var id = fileURL.lastPathComponent
        var title = fileURL.deletingPathExtension().lastPathComponent
        var pinned = false
        var updatedAt = fallbackDate

        for line in lines[1..<endIdx] {
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIdx].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }

            switch key {
            case "id":
                if !value.isEmpty { id = value }
            case "title":
                if !value.isEmpty { title = value }
            case "pinned":
                pinned = (value.lowercased() == "true")
            case "updatedAt":
                if let date = Self.isoFormatter.date(from: value) ?? Self.fallbackISOFormatter.date(from: value) {
                    updatedAt = date
                }
            default:
                break
            }
        }

        var bodyLines = Array(lines[(endIdx + 1)...])
        if bodyLines.first?.isEmpty == true {
            bodyLines.removeFirst()
        }
        let body = bodyLines.joined(separator: "\n")

        return NoteItem(
            id: id,
            title: title,
            body: body,
            isPinned: pinned,
            updatedAt: updatedAt,
            fileURL: fileURL
        )
    }

    private func inferTitle(fromBody body: String, fallbackURL: URL) -> String {
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                let heading = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { return heading }
            }
        }
        return fallbackURL.deletingPathExtension().lastPathComponent
    }

    private func makeUniqueFileName(baseTitle: String, id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = baseTitle
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .unicodeScalars
            .filter { allowed.contains($0) }
        let slug = String(String.UnicodeScalarView(cleaned).prefix(32))
        let prefix = slug.isEmpty ? "note" : slug
        let shortID = String(id.prefix(8))
        return "\(prefix)-\(shortID).md"
    }
}
