import AppKit
import CryptoKit
import Foundation

/// Memory-bounded thumbnail cache cleared whenever the floating panel hides.
public final class ThumbnailCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSImage>()

    public init(countLimit: Int = 40, totalCostLimitBytes: Int = 20 * 1024 * 1024) {
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimitBytes
    }

    public func thumbnail(forKey key: String, imageURL: URL, maxDimension: CGFloat = 64) -> NSImage? {
        let nsKey = key as NSString
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        guard let image = NSImage(contentsOf: imageURL) else { return nil }
        let thumb = Self.resized(image, maxDimension: maxDimension)
        let cost = Int(thumb.size.width * thumb.size.height * 4)
        cache.setObject(thumb, forKey: nsKey, cost: max(cost, 1024))
        return thumb
    }

    public func purge() {
        cache.removeAllObjects()
    }

    private static func resized(_ image: NSImage, maxDimension: CGFloat) -> NSImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(maxDimension / size.width, maxDimension / size.height, 1.0)
        if scale >= 1.0 { return image }

        let targetSize = NSSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let result = NSImage(size: targetSize)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        result.unlockFocus()
        return result
    }
}

/// Persistent SQLite + on-disk image storage for clipboard history.
public final class ClipboardStore: @unchecked Sendable {
    public let database: SQLiteDatabase
    public let imagesDirectory: URL
    public let thumbnailCache = ThumbnailCache()

    public init(database: SQLiteDatabase, imagesDirectory: URL) throws {
        self.database = database
        self.imagesDirectory = imagesDirectory
        try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try createSchema()
    }

    private func createSchema() throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS clipboard_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                content_type TEXT NOT NULL,
                title TEXT NOT NULL,
                text_content TEXT,
                content_hash TEXT NOT NULL UNIQUE,
                image_file_name TEXT,
                image_width INTEGER,
                image_height INTEGER,
                file_paths_json TEXT,
                source_app_name TEXT,
                source_bundle_id TEXT,
                character_count INTEGER NOT NULL DEFAULT 0,
                word_count INTEGER NOT NULL DEFAULT 0,
                byte_size INTEGER NOT NULL DEFAULT 0,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                copied_at REAL NOT NULL
            );
            """)
        try database.execute("""
            CREATE INDEX IF NOT EXISTS idx_clipboard_order
            ON clipboard_items (is_pinned DESC, copied_at DESC);
            """)
    }

    @discardableResult
    public func upsertText(
        _ text: String,
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        copiedAt: Date = Date()
    ) throws -> ClipboardItem {
        let isLink = Self.isHTTPURL(text)
        let type: ClipboardContentType = isLink ? .link : .text
        let hashInput = "\(type.rawValue):\(text)"
        let hash = Self.sha256Hex(Data(hashInput.utf8))
        let title = Self.firstLinePreview(text)
        let charCount = text.count
        let wordCount = Self.countWords(in: text)
        let byteSize = text.utf8.count

        return try upsertRow(
            contentType: type,
            title: title,
            textContent: text,
            contentHash: hash,
            imageFileName: nil,
            imageWidth: nil,
            imageHeight: nil,
            filePaths: [],
            sourceAppName: sourceAppName,
            sourceBundleID: sourceBundleID,
            characterCount: charCount,
            wordCount: wordCount,
            byteSize: byteSize,
            copiedAt: copiedAt
        )
    }

    @discardableResult
    public func upsertFiles(
        _ paths: [String],
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        copiedAt: Date = Date()
    ) throws -> ClipboardItem {
        let normalized = paths.filter { !$0.isEmpty }
        let joined = normalized.joined(separator: "\n")
        let hash = Self.sha256Hex(Data("file:\(joined)".utf8))
        let firstFileName = normalized.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "文件"
        let title = normalized.count > 1 ? "\(firstFileName) (+\(normalized.count - 1))" : firstFileName

        return try upsertRow(
            contentType: .file,
            title: title,
            textContent: joined,
            contentHash: hash,
            imageFileName: nil,
            imageWidth: nil,
            imageHeight: nil,
            filePaths: normalized,
            sourceAppName: sourceAppName,
            sourceBundleID: sourceBundleID,
            characterCount: joined.count,
            wordCount: normalized.count,
            byteSize: joined.utf8.count,
            copiedAt: copiedAt
        )
    }

    @discardableResult
    public func upsertImage(
        pngData: Data,
        width: Int,
        height: Int,
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        copiedAt: Date = Date()
    ) throws -> ClipboardItem {
        let hash = Self.sha256Hex(pngData)
        let fileName = "\(String(hash.prefix(24))).png"
        let fileURL = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try pngData.write(to: fileURL, options: .atomic)
        }
        let title = "图片 (\(width)×\(height))"

        return try upsertRow(
            contentType: .image,
            title: title,
            textContent: nil,
            contentHash: hash,
            imageFileName: fileName,
            imageWidth: width,
            imageHeight: height,
            filePaths: [],
            sourceAppName: sourceAppName,
            sourceBundleID: sourceBundleID,
            characterCount: 0,
            wordCount: 0,
            byteSize: pngData.count,
            copiedAt: copiedAt
        )
    }

    public func fetch(
        query: String = "",
        filterType: ClipboardContentType? = nil,
        limit: Int = 200
    ) throws -> [ClipboardItem] {
        var conditions: [String] = []
        var bindings: [SQLiteValue] = []

        if let filterType {
            conditions.append("content_type = ?")
            bindings.append(.text(filterType.rawValue))
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            let pattern = "%\(trimmedQuery)%"
            conditions.append("(title LIKE ? OR text_content LIKE ? OR source_app_name LIKE ?)")
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }

        let whereClause = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        let sql = """
            SELECT * FROM clipboard_items
            \(whereClause)
            ORDER BY is_pinned DESC, copied_at DESC
            LIMIT ?;
            """
        bindings.append(.int(Int64(max(1, limit))))
        let rows = try database.query(sql, bindings: bindings)
        return rows.compactMap(Self.decodeRow)
    }

    public func togglePin(id: Int64) throws {
        try database.execute(
            "UPDATE clipboard_items SET is_pinned = CASE WHEN is_pinned = 1 THEN 0 ELSE 1 END WHERE id = ?;",
            bindings: [.int(id)]
        )
    }

    public func delete(id: Int64) throws {
        let rows = try database.query(
            "SELECT image_file_name FROM clipboard_items WHERE id = ?;",
            bindings: [.int(id)]
        )
        try database.execute("DELETE FROM clipboard_items WHERE id = ?;", bindings: [.int(id)])
        for row in rows {
            if let fileName = row["image_file_name"]?.stringValue {
                removeImageFileIfUnreferenced(fileName: fileName)
            }
        }
    }

    public func clearUnpinned() throws {
        let rows = try database.query(
            "SELECT image_file_name FROM clipboard_items WHERE is_pinned = 0 AND image_file_name IS NOT NULL;"
        )
        try database.execute("DELETE FROM clipboard_items WHERE is_pinned = 0;")
        for row in rows {
            if let fileName = row["image_file_name"]?.stringValue {
                removeImageFileIfUnreferenced(fileName: fileName)
            }
        }
    }

    public func clearAll() throws {
        try database.execute("DELETE FROM clipboard_items;")
        let files = (try? FileManager.default.contentsOfDirectory(at: imagesDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
        thumbnailCache.purge()
    }

    public func prune(retentionDays: Int, maxItems: Int, now: Date = Date()) throws {
        if retentionDays > 0 {
            let cutoff = now.timeIntervalSince1970 - TimeInterval(retentionDays * 86_400)
            let oldImages = try database.query(
                "SELECT image_file_name FROM clipboard_items WHERE is_pinned = 0 AND copied_at < ? AND image_file_name IS NOT NULL;",
                bindings: [.double(cutoff)]
            )
            try database.execute(
                "DELETE FROM clipboard_items WHERE is_pinned = 0 AND copied_at < ?;",
                bindings: [.double(cutoff)]
            )
            for row in oldImages {
                if let fileName = row["image_file_name"]?.stringValue {
                    removeImageFileIfUnreferenced(fileName: fileName)
                }
            }
        }

        if maxItems > 0 {
            let overflowRows = try database.query(
                """
                SELECT id, image_file_name FROM clipboard_items
                WHERE is_pinned = 0
                ORDER BY copied_at DESC
                LIMIT -1 OFFSET ?;
                """,
                bindings: [.int(Int64(maxItems))]
            )
            for row in overflowRows {
                if let id = row["id"]?.intValue {
                    try database.execute("DELETE FROM clipboard_items WHERE id = ?;", bindings: [.int(id)])
                }
                if let fileName = row["image_file_name"]?.stringValue {
                    removeImageFileIfUnreferenced(fileName: fileName)
                }
            }
        }
    }

    public func imageURL(for item: ClipboardItem) -> URL? {
        guard let fileName = item.imageFileName, !fileName.isEmpty else { return nil }
        return imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
    }

    public func totalImageCacheBytes() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return files.reduce(0) { sum, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return sum + Int64(values?.fileSize ?? 0)
        }
    }

    // MARK: - Helpers

    private func upsertRow(
        contentType: ClipboardContentType,
        title: String,
        textContent: String?,
        contentHash: String,
        imageFileName: String?,
        imageWidth: Int?,
        imageHeight: Int?,
        filePaths: [String],
        sourceAppName: String?,
        sourceBundleID: String?,
        characterCount: Int,
        wordCount: Int,
        byteSize: Int,
        copiedAt: Date
    ) throws -> ClipboardItem {
        let existing = try database.query(
            "SELECT id, is_pinned FROM clipboard_items WHERE content_hash = ? LIMIT 1;",
            bindings: [.text(contentHash)]
        )

        let filePathsJSON: String?
        if filePaths.isEmpty {
            filePathsJSON = nil
        } else if let encoded = try? JSONEncoder().encode(filePaths),
                  let str = String(data: encoded, encoding: .utf8) {
            filePathsJSON = str
        } else {
            filePathsJSON = nil
        }

        if let existingRow = existing.first, let existingID = existingRow["id"]?.intValue {
            try database.execute(
                """
                UPDATE clipboard_items
                SET copied_at = ?,
                    source_app_name = COALESCE(?, source_app_name),
                    source_bundle_id = COALESCE(?, source_bundle_id)
                WHERE id = ?;
                """,
                bindings: [
                    .double(copiedAt.timeIntervalSince1970),
                    sourceAppName.map { .text($0) } ?? .null,
                    sourceBundleID.map { .text($0) } ?? .null,
                    .int(existingID)
                ]
            )
            let updated = try database.query("SELECT * FROM clipboard_items WHERE id = ?;", bindings: [.int(existingID)])
            if let first = updated.first, let decoded = Self.decodeRow(first) {
                return decoded
            }
        }

        try database.execute(
            """
            INSERT INTO clipboard_items (
                content_type, title, text_content, content_hash,
                image_file_name, image_width, image_height, file_paths_json,
                source_app_name, source_bundle_id,
                character_count, word_count, byte_size, is_pinned, copied_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?);
            """,
            bindings: [
                .text(contentType.rawValue),
                .text(title),
                textContent.map { .text($0) } ?? .null,
                .text(contentHash),
                imageFileName.map { .text($0) } ?? .null,
                imageWidth.map { .int(Int64($0)) } ?? .null,
                imageHeight.map { .int(Int64($0)) } ?? .null,
                filePathsJSON.map { .text($0) } ?? .null,
                sourceAppName.map { .text($0) } ?? .null,
                sourceBundleID.map { .text($0) } ?? .null,
                .int(Int64(characterCount)),
                .int(Int64(wordCount)),
                .int(Int64(byteSize)),
                .double(copiedAt.timeIntervalSince1970)
            ]
        )

        let insertedID = database.lastInsertRowID()
        return ClipboardItem(
            id: insertedID,
            contentType: contentType,
            title: title,
            textContent: textContent,
            contentHash: contentHash,
            imageFileName: imageFileName,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            filePaths: filePaths,
            sourceAppName: sourceAppName,
            sourceBundleID: sourceBundleID,
            characterCount: characterCount,
            wordCount: wordCount,
            byteSize: byteSize,
            isPinned: false,
            copiedAt: copiedAt
        )
    }

    private func removeImageFileIfUnreferenced(fileName: String) {
        let countRows = try? database.query(
            "SELECT COUNT(*) AS cnt FROM clipboard_items WHERE image_file_name = ?;",
            bindings: [.text(fileName)]
        )
        let count = countRows?.first?["cnt"]?.intValue ?? 0
        guard count == 0 else { return }
        let url = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
        try? FileManager.default.removeItem(at: url)
    }

    private static func decodeRow(_ row: [String: SQLiteValue]) -> ClipboardItem? {
        guard
            let id = row["id"]?.intValue,
            let typeRaw = row["content_type"]?.stringValue,
            let type = ClipboardContentType(rawValue: typeRaw),
            let title = row["title"]?.stringValue,
            let hash = row["content_hash"]?.stringValue
        else {
            return nil
        }

        var paths: [String] = []
        if let jsonStr = row["file_paths_json"]?.stringValue,
           let data = jsonStr.data(using: .utf8),
           let decodedPaths = try? JSONDecoder().decode([String].self, from: data) {
            paths = decodedPaths
        }

        return ClipboardItem(
            id: id,
            contentType: type,
            title: title,
            textContent: row["text_content"]?.stringValue,
            contentHash: hash,
            imageFileName: row["image_file_name"]?.stringValue,
            imageWidth: row["image_width"]?.intValue.map { Int($0) },
            imageHeight: row["image_height"]?.intValue.map { Int($0) },
            filePaths: paths,
            sourceAppName: row["source_app_name"]?.stringValue,
            sourceBundleID: row["source_bundle_id"]?.stringValue,
            characterCount: Int(row["character_count"]?.intValue ?? 0),
            wordCount: Int(row["word_count"]?.intValue ?? 0),
            byteSize: Int(row["byte_size"]?.intValue ?? 0),
            isPinned: (row["is_pinned"]?.intValue ?? 0) != 0,
            copiedAt: Date(timeIntervalSince1970: row["copied_at"]?.doubleValue ?? 0)
        )
    }

    private static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func firstLinePreview(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "(空白文本)" }
        let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        if line.count > 140 {
            return String(line.prefix(140)) + "…"
        }
        return line
    }

    private static func countWords(in text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    private static func isHTTPURL(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) else { return false }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host?.isEmpty == false else {
            return false
        }
        return true
    }
}
