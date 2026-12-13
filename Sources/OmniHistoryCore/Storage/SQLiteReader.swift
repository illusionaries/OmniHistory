import Foundation
import SQLite3

public enum SQLiteValue: Sendable, Hashable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    public var stringValue: String? {
        switch self {
        case .text(let s): return s
        case .blob(let data): return String(data: data, encoding: .utf8)
        default: return nil
        }
    }

    public var intValue: Int? {
        if case .integer(let i) = self { return Int(i) }
        return nil
    }

    public var int64Value: Int64? {
        if case .integer(let i) = self { return i }
        return nil
    }
}

public final class SQLiteReader {
    private var db: OpaquePointer?

    /// Opens a SQLite database in read-only mode.
    /// When `immutableFallback` is true, automatically retries with `SQLITE_OPEN_URI` + `?mode=ro&immutable=1`
    /// if a WAL-mode database cannot be opened normally due to shm/wal permissions.
    public init?(path: String, immutableFallback: Bool = true) {
        guard FileManager.default.fileExists(atPath: path) else { return nil }

        if let handle = Self.openStandardReadOnly(path: path) {
            // Verify readability with a lightweight pragma check; WAL DBs without shm write access fail here
            if Self.canReadSchema(handle) {
                self.db = handle
                return
            }
            sqlite3_close(handle)
        }

        if immutableFallback, let handle = Self.openImmutableURI(path: path) {
            if Self.canReadSchema(handle) {
                self.db = handle
                return
            }
            sqlite3_close(handle)
        }

        return nil
    }

    deinit {
        if let db {
            sqlite3_close(db)
            sqlite3_release_memory(Int32.max)
        }
    }

    private static func openStandardReadOnly(path: String) -> OpaquePointer? {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
            if let handle { sqlite3_close(handle) }
            return nil
        }
        sqlite3_busy_timeout(opened, 1000)
        sqlite3_exec(opened, "PRAGMA cache_size = -128;", nil, nil, nil)
        return opened
    }

    private static func openImmutableURI(path: String) -> OpaquePointer? {
        var handle: OpaquePointer?
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let uri = "file:\(escaped)?mode=ro&immutable=1"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
            if let handle { sqlite3_close(handle) }
            return nil
        }
        sqlite3_busy_timeout(opened, 1000)
        sqlite3_exec(opened, "PRAGMA cache_size = -128;", nil, nil, nil)
        return opened
    }

    private static func canReadSchema(_ handle: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, "SELECT 1 FROM sqlite_master LIMIT 1;", -1, &stmt, nil)
        if let stmt { sqlite3_finalize(stmt) }
        return rc == SQLITE_OK
    }

    public func tableColumns(table: String) -> Set<String> {
        let rows = query("PRAGMA table_info(\(table));")
        var columns = Set<String>()
        for row in rows {
            if let name = row["name"]?.stringValue {
                columns.insert(name)
            }
        }
        return columns
    }

    public func tableExists(_ table: String) -> Bool {
        let rows = query(
            "SELECT name FROM sqlite_master WHERE type='table' AND name=?;",
            bindings: [.text(table)]
        )
        return !rows.isEmpty
    }

    public func query(_ sql: String, bindings: [SQLiteValue] = []) -> [[String: SQLiteValue]] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in bindings.enumerated() {
            let bindIndex = Int32(index + 1)
            switch value {
            case .null:
                sqlite3_bind_null(statement, bindIndex)
            case .integer(let i):
                sqlite3_bind_int64(statement, bindIndex, i)
            case .real(let r):
                sqlite3_bind_double(statement, bindIndex, r)
            case .text(let s):
                sqlite3_bind_text(statement, bindIndex, s, -1, transient)
            case .blob(let data):
                data.withUnsafeBytes { rawBuffer in
                    _ = sqlite3_bind_blob(statement, bindIndex, rawBuffer.baseAddress, Int32(data.count), transient)
                }
            }
        }

        let columnCount = sqlite3_column_count(statement)
        var columnNames: [String] = []
        columnNames.reserveCapacity(Int(columnCount))
        for i in 0..<columnCount {
            if let cName = sqlite3_column_name(statement, i) {
                columnNames.append(String(cString: cName))
            } else {
                columnNames.append("col_\(i)")
            }
        }

        var rows: [[String: SQLiteValue]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: SQLiteValue] = [:]
            row.reserveCapacity(Int(columnCount))
            for i in 0..<columnCount {
                let name = columnNames[Int(i)]
                let colType = sqlite3_column_type(statement, i)
                switch colType {
                case SQLITE_NULL:
                    row[name] = .null
                case SQLITE_INTEGER:
                    row[name] = .integer(sqlite3_column_int64(statement, i))
                case SQLITE_FLOAT:
                    row[name] = .real(sqlite3_column_double(statement, i))
                case SQLITE_TEXT:
                    if let cText = sqlite3_column_text(statement, i) {
                        row[name] = .text(String(cString: cText))
                    } else {
                        row[name] = .text("")
                    }
                case SQLITE_BLOB:
                    let byteCount = Int(sqlite3_column_bytes(statement, i))
                    if byteCount > 0, let bytes = sqlite3_column_blob(statement, i) {
                        row[name] = .blob(Data(bytes: bytes, count: byteCount))
                    } else {
                        row[name] = .blob(Data())
                    }
                default:
                    row[name] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }
}
