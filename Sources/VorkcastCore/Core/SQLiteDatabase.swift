import Foundation
import SQLite3

public enum SQLiteError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        case .stepFailed(let msg): return "SQLite step failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Equatable, Sendable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public var intValue: Int64? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int64(v)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .text(let s): return s
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        default: return nil
        }
    }

    public var dataValue: Data? {
        if case .blob(let d) = self { return d }
        return nil
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Lightweight, dependency-free wrapper over system sqlite3.
public final class SQLiteDatabase: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()

    public init(url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(url.path, &handle, flags, nil) != SQLITE_OK {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            if let handle { sqlite3_close_v2(handle) }
            throw SQLiteError.openFailed(message)
        }
        self.db = handle

        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA busy_timeout=3000;")
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    public func execute(_ sql: String, bindings: [SQLiteValue] = []) throws {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare(sql, bindings: bindings)
        defer { sqlite3_finalize(stmt) }

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE {
                break
            } else if rc == SQLITE_ROW {
                continue
            } else {
                throw SQLiteError.stepFailed(lastErrorMessage())
            }
        }
    }

    public func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [[String: SQLiteValue]] {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare(sql, bindings: bindings)
        defer { sqlite3_finalize(stmt) }

        var rows: [[String: SQLiteValue]] = []
        let columnCount = sqlite3_column_count(stmt)

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var row: [String: SQLiteValue] = [:]
                for index in 0..<columnCount {
                    guard let cName = sqlite3_column_name(stmt, index) else { continue }
                    let name = String(cString: cName)
                    let colType = sqlite3_column_type(stmt, index)
                    let value: SQLiteValue
                    switch colType {
                    case SQLITE_INTEGER:
                        value = .int(sqlite3_column_int64(stmt, index))
                    case SQLITE_FLOAT:
                        value = .double(sqlite3_column_double(stmt, index))
                    case SQLITE_TEXT:
                        if let cStr = sqlite3_column_text(stmt, index) {
                            value = .text(String(cString: cStr))
                        } else {
                            value = .null
                        }
                    case SQLITE_BLOB:
                        let length = Int(sqlite3_column_bytes(stmt, index))
                        if let bytes = sqlite3_column_blob(stmt, index), length > 0 {
                            value = .blob(Data(bytes: bytes, count: length))
                        } else {
                            value = .blob(Data())
                        }
                    default:
                        value = .null
                    }
                    row[name] = value
                }
                rows.append(row)
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.stepFailed(lastErrorMessage())
            }
        }
        return rows
    }

    public func lastInsertRowID() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return 0 }
        return sqlite3_last_insert_rowid(db)
    }

    private func prepare(_ sql: String, bindings: [SQLiteValue]) throws -> OpaquePointer? {
        guard let db else {
            throw SQLiteError.openFailed("Database handle is closed")
        }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            throw SQLiteError.prepareFailed(lastErrorMessage())
        }
        for (idx, value) in bindings.enumerated() {
            let bindIndex = Int32(idx + 1)
            let rc: Int32
            switch value {
            case .null:
                rc = sqlite3_bind_null(stmt, bindIndex)
            case .int(let v):
                rc = sqlite3_bind_int64(stmt, bindIndex, v)
            case .double(let v):
                rc = sqlite3_bind_double(stmt, bindIndex, v)
            case .text(let s):
                rc = sqlite3_bind_text(stmt, bindIndex, s, -1, sqliteTransient)
            case .blob(let data):
                rc = data.withUnsafeBytes { rawBuffer in
                    sqlite3_bind_blob(stmt, bindIndex, rawBuffer.baseAddress, Int32(data.count), sqliteTransient)
                }
            }
            if rc != SQLITE_OK {
                sqlite3_finalize(stmt)
                throw SQLiteError.prepareFailed(lastErrorMessage())
            }
        }
        return stmt
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Closed database" }
        return String(cString: sqlite3_errmsg(db))
    }
}
